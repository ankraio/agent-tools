#!/usr/bin/env bash
set -euo pipefail

# Installs the fix-bead skill for Claude Code. User scope (~/.claude/skills)
# by default so it is available in every repo; --project installs it into a
# single checkout's .claude/skills instead, where it can be committed and shared.
SKILL_NAME="fix-bead"
SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_SKILL="${SOURCE_DIR}/SKILL.md"
SCOPE="user"
PROJECT_DIR=""
FORCE=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [--project [DIR]] [--force]

  (no args)          install to ~/.claude/skills/fix-bead
  --project [DIR]    install to DIR/.claude/skills/fix-bead (default: cwd)
  --force            install even if unfilled {{PLACEHOLDERS}} remain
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
    --force)
      FORCE=1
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

if [[ ! -f "${SOURCE_SKILL}" ]]; then
  echo "Missing ${SOURCE_SKILL}; share install.sh and SKILL.md together." >&2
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

# An unconfigured copy sends the agent to repos, statuses and commands that do
# not exist, which is worse than having no skill at all. Match the placeholder
# syntax itself, not a bare '{{'. The skill's own prose tells the reader to grep
# for one, and that mention must not keep a configured copy from installing.
PLACEHOLDER_RE='\{\{[A-Z][A-Z_]*\**\}\}'
if grep -qE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}"; then
  left="$(grep -cE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}")"
  if [[ "${FORCE}" -eq 1 ]]; then
    echo "Warning: ${left} line(s) still contain placeholders; installing anyway (--force)." >&2
  else
    echo "${SOURCE_SKILL} still contains placeholders on ${left} line(s)." >&2
    echo "Fill in section 0 (Configuration) first, or pass --force." >&2
    echo "  grep -nE '${PLACEHOLDER_RE}' ${SOURCE_SKILL}" >&2
    exit 1
  fi
fi

# The skill drives the tracker with bd and GitHub with gh. Missing either is not
# a reason to refuse (this may be a different machine from the one that runs
# agents), but it is worth saying before the first run finds out.
for tool in bd gh git; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Note: '${tool}' is not on PATH here. The skill needs it wherever agents run." >&2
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
TARGET_SKILL="${TARGET_DIR}/SKILL.md"

if [[ "${SOURCE_SKILL}" -ef "${TARGET_SKILL}" ]]; then
  echo "Source and target are the same file; nothing to do."
  exit 0
fi

mkdir -p "${TARGET_DIR}"
/usr/bin/install -m 0644 "${SOURCE_SKILL}" "${TARGET_SKILL}"

echo "Installed ${SKILL_NAME} (${SCOPE} scope): ${TARGET_SKILL}"
echo "Use it with /${SKILL_NAME} <bead-id> in a new Claude Code session."
