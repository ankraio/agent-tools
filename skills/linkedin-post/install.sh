#!/usr/bin/env bash
set -euo pipefail

# Installs the linkedin-post skill for Claude Code. User scope (~/.claude/skills)
# by default so it is available in every repo; --project installs it into a
# single checkout's .claude/skills instead, where it can be committed and shared.
#
# SKILL.md is the process, checks/lint-post.py is the mechanical half, and
# reference/ carries a worked example. They have to land together. A SKILL.md
# that names a linter which did not install is worse than one that never
# mentioned it.
SKILL_NAME="linkedin-post"
SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_SKILL="${SOURCE_DIR}/SKILL.md"
SOURCE_CHECKS="${SOURCE_DIR}/checks"
SOURCE_REFERENCE="${SOURCE_DIR}/reference"
SCOPE="user"
PROJECT_DIR=""
FORCE=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [--project [DIR]] [--force]

  (no args)          install to ~/.claude/skills/linkedin-post
  --project [DIR]    install to DIR/.claude/skills/linkedin-post (default: cwd)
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
  echo "Missing ${SOURCE_SKILL}; share install.sh, SKILL.md, checks/ and reference/ together." >&2
  exit 1
fi
if [[ ! -f "${SOURCE_CHECKS}/lint-post.py" ]]; then
  echo "Missing ${SOURCE_CHECKS}/lint-post.py; SKILL.md tells the agent to run it." >&2
  exit 1
fi

# A skill without frontmatter loads as an unnamed no-op rather than failing
# loudly, so check the required keys before copying anything.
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
if ! grep -qxE "name: ${SKILL_NAME}" "${SOURCE_SKILL}"; then
  echo "${SOURCE_SKILL} does not declare 'name: ${SKILL_NAME}'; it would install under the wrong name." >&2
  exit 1
fi

# An unconfigured copy writes posts for a company and an audience that do not
# exist, which is worse than having no skill at all. Match the placeholder
# syntax itself, not a bare '{{'. The skill's own prose tells the reader to grep
# for one, and that mention must not keep a configured copy from installing.
PLACEHOLDER_RE='\{\{[A-Z][A-Z_]*\**\}\}'
if grep -qE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}"; then
  left="$(grep -cE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}")"
  if [[ "${FORCE}" -eq 1 ]]; then
    echo "Warning: ${left} line(s) still contain placeholders; installing anyway (--force)." >&2
  else
    echo "${SOURCE_SKILL} still contains placeholders on ${left} line(s)." >&2
    echo "Fill in the Configuration table first, or pass --force." >&2
    echo "  grep -nE '${PLACEHOLDER_RE}' ${SOURCE_SKILL}" >&2
    exit 1
  fi
fi

if [[ "${SCOPE}" == "project" ]]; then
  if [[ ! -d "${PROJECT_DIR}" ]]; then
    echo "No such directory: ${PROJECT_DIR}" >&2
    exit 1
  fi
  SKILLS_DIR="$(cd -- "${PROJECT_DIR}" && pwd -P)/.claude/skills"
else
  SKILLS_DIR="${HOME}/.claude/skills"
fi
TARGET_DIR="${SKILLS_DIR}/${SKILL_NAME}"

if [[ "${SOURCE_DIR}" -ef "${TARGET_DIR}" ]]; then
  echo "Source and target are the same directory; nothing to do."
  exit 0
fi

mkdir -p "${TARGET_DIR}/checks" "${TARGET_DIR}/reference"
/usr/bin/install -m 0644 "${SOURCE_SKILL}" "${TARGET_DIR}/SKILL.md"
for f in "${SOURCE_CHECKS}"/*.py; do
  [[ -f "$f" ]] || continue
  /usr/bin/install -m 0755 "$f" "${TARGET_DIR}/checks/$(basename "$f")"
done
for f in "${SOURCE_REFERENCE}"/*; do
  [[ -f "$f" ]] || continue
  /usr/bin/install -m 0644 "$f" "${TARGET_DIR}/reference/$(basename "$f")"
done

echo "Installed ${SKILL_NAME} (${SCOPE} scope) under ${SKILLS_DIR}"
echo
echo "Lint a draft with:"
echo "  python3 ${TARGET_DIR}/checks/lint-post.py draft.txt [--image] [--strict]"
echo
echo "Use it with /${SKILL_NAME} in a new Claude Code session."
