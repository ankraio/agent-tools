#!/usr/bin/env bash
set -euo pipefail

# Installs the perf-suite skill for Claude Code. User scope (~/.claude/skills)
# by default so it is available in every repo; --project installs it into a
# single checkout's .claude/skills instead, where it can be committed and shared.
#
# Unlike a prose-only skill, this one ships a runner and manifests. SKILL.md
# calls run.sh from its own directory, so all of them are copied together.
SKILL_NAME="perf-suite"
SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_SKILL="${SOURCE_DIR}/SKILL.md"
MANIFESTS=(00-base.yaml 10-k6-job.yaml 20-iperf3-client-job.yaml 30-node-bench-job.yaml)
SCOPE="user"
PROJECT_DIR=""

usage() {
  cat <<'EOF'
Usage: ./install.sh [--project [DIR]]

  (no args)          install to ~/.claude/skills/perf-suite
  --project [DIR]    install to DIR/.claude/skills/perf-suite (default: cwd)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project)
      SCOPE="project"
      if [[ -n "${2:-}" && "${2:0:2}" != "--" ]]; then
        PROJECT_DIR="$2"
        shift
      else
        PROJECT_DIR="$PWD"
      fi
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

# Check every file before copying any, so a partial checkout cannot leave a
# skill installed that points at a runner or manifest that is not there.
missing=0
for f in SKILL.md README.md run.sh "${MANIFESTS[@]/#/manifests/}"; do
  if [[ ! -f "${SOURCE_DIR}/${f}" ]]; then
    echo "Missing ${SOURCE_DIR}/${f}" >&2
    missing=1
  fi
done
if [[ "${missing}" -ne 0 ]]; then
  echo "Run install.sh from a complete copy of skills/perf-suite." >&2
  exit 1
fi

# A skill without frontmatter loads as an unnamed no-op rather than failing
# loudly, so check the two required keys before copying anything.
if ! head -n 1 "${SOURCE_SKILL}" | grep -qx -- '---'; then
  echo "${SOURCE_SKILL} has no YAML frontmatter; refusing to install." >&2
  exit 1
fi
for key in name description; do
  if ! grep -qE "^${key}:" "${SOURCE_SKILL}"; then
    echo "${SOURCE_SKILL} is missing the '${key}:' frontmatter key." >&2
    exit 1
  fi
done

if [[ "${SCOPE}" == "project" ]]; then
  if [[ ! -d "${PROJECT_DIR}" ]]; then
    echo "No such directory: ${PROJECT_DIR}" >&2
    exit 1
  fi
  TARGET_DIR="$(cd -- "${PROJECT_DIR}" && pwd -P)/.claude/skills/${SKILL_NAME}"
else
  TARGET_DIR="${HOME}/.claude/skills/${SKILL_NAME}"
fi

if [[ "${SOURCE_SKILL}" -ef "${TARGET_DIR}/SKILL.md" ]]; then
  echo "Source and target are the same directory; nothing to do."
  exit 0
fi

mkdir -p "${TARGET_DIR}/manifests"
/usr/bin/install -m 0644 "${SOURCE_SKILL}" "${TARGET_DIR}/SKILL.md"
/usr/bin/install -m 0644 "${SOURCE_DIR}/README.md" "${TARGET_DIR}/README.md"
/usr/bin/install -m 0755 "${SOURCE_DIR}/run.sh" "${TARGET_DIR}/run.sh"
for m in "${MANIFESTS[@]}"; do
  /usr/bin/install -m 0644 "${SOURCE_DIR}/manifests/${m}" "${TARGET_DIR}/manifests/${m}"
done

echo "Installed ${SKILL_NAME} (${SCOPE} scope): ${TARGET_DIR}"
echo "Ask Claude Code to benchmark a cluster, or use /${SKILL_NAME} in a new session."
echo "Without Claude: ${TARGET_DIR}/run.sh"
