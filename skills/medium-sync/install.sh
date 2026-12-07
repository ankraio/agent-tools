#!/usr/bin/env bash
set -euo pipefail

# Installs the medium-sync skill for Claude Code. User scope (~/.claude/skills)
# by default so it is available in every repo; --project installs it into a
# single checkout's .claude/skills instead, where it can be committed and shared.
#
# Unlike a plain-prompt skill, this one ships the rig it drives. SKILL.md is the
# process, rig/ is the scripts it runs, and the two have to land together.
SKILL_NAME="medium-sync"
SOURCE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_SKILL="${SOURCE_DIR}/SKILL.md"
SOURCE_RIG="${SOURCE_DIR}/rig"
CONFIG_NAME="medium-sync.config.json"
SCOPE="user"
PROJECT_DIR=""
FORCE=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [--project [DIR]] [--force]

  (no args)          install to ~/.claude/skills/medium-sync
  --project [DIR]    install to DIR/.claude/skills/medium-sync (default: cwd)
  --force            install even if SKILL.md has unfilled {{PLACEHOLDERS}}
                     or the rig config is missing or fails its check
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

refuse() {
  # Print the reason, then stop unless --force was given.
  for line in "$@"; do echo "${line}" >&2; done
  if [[ "${FORCE}" -eq 1 ]]; then
    echo "Installing anyway (--force)." >&2
  else
    exit 1
  fi
}

if [[ ! -f "${SOURCE_SKILL}" ]]; then
  echo "Missing ${SOURCE_SKILL}; share install.sh, SKILL.md and rig/ together." >&2
  exit 1
fi
if [[ ! -d "${SOURCE_RIG}" ]]; then
  echo "Missing ${SOURCE_RIG}; the skill is inert without the scripts it drives." >&2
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

# An unconfigured copy sends the agent launching a Chrome binary and fetching
# URLs that do not exist, which is worse than having no skill at all. Match the
# placeholder syntax itself, not a bare '{{', so prose that mentions the syntax
# cannot keep a configured copy from installing.
PLACEHOLDER_RE='\{\{[A-Z][A-Z_]*\**\}\}'
if grep -qE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}"; then
  left="$(grep -cE "${PLACEHOLDER_RE}" "${SOURCE_SKILL}")"
  refuse "${SOURCE_SKILL} still contains placeholders on ${left} line(s)." \
    "Fill in section 0 (Configuration) first, or pass --force." \
    "  grep -nE '${PLACEHOLDER_RE}' ${SOURCE_SKILL}"
fi

# The rig's half of the configuration. MEDIUM_SYNC_CONFIG, when set, names a
# config kept outside the rig; the rig reads it at runtime only if that variable
# is also set in the session that runs it.
if [[ -n "${MEDIUM_SYNC_CONFIG:-}" ]]; then
  CHECK_CONFIG="${MEDIUM_SYNC_CONFIG}"
  COPY_CONFIG=0
else
  CHECK_CONFIG="${SOURCE_RIG}/${CONFIG_NAME}"
  COPY_CONFIG=1
fi
if [[ ! -f "${CHECK_CONFIG}" ]]; then
  refuse "No rig config at ${CHECK_CONFIG}." \
    "Copy rig/config.example.json to rig/${CONFIG_NAME} and fill it in, or pass --force."
elif ! command -v node >/dev/null 2>&1; then
  refuse "node is not on PATH, so the rig config cannot be checked (and the rig cannot run)."
elif ! check_out="$(MEDIUM_SYNC_CONFIG="${CHECK_CONFIG}" node "${SOURCE_RIG}/config.mjs" --check 2>&1)"; then
  refuse "${CHECK_CONFIG} is not usable yet:" "${check_out}"
fi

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
TARGET_RIG="${TARGET_DIR}/rig"

if [[ "${SOURCE_DIR}" -ef "${TARGET_DIR}" ]]; then
  echo "Source and target are the same directory; nothing to do."
  exit 0
fi

mkdir -p "${TARGET_RIG}"
/usr/bin/install -m 0644 "${SOURCE_SKILL}" "${TARGET_SKILL}"

# Copy the tracked rig files only. og/, specs/, imgs/, charts/ and node_modules
# are downloaded or generated per machine, and an installed-over copy of them
# would be stale the moment the blog changes.
for f in "${SOURCE_RIG}"/*.mjs "${SOURCE_RIG}"/*.example.json \
  "${SOURCE_RIG}"/package.json "${SOURCE_RIG}"/package-lock.json \
  "${SOURCE_RIG}"/README.md "${SOURCE_RIG}"/.gitignore; do
  [[ -f "$f" ]] || continue
  /usr/bin/install -m 0644 "$f" "${TARGET_RIG}/$(basename "$f")"
done
if [[ "${COPY_CONFIG}" -eq 1 && -f "${SOURCE_RIG}/${CONFIG_NAME}" ]]; then
  /usr/bin/install -m 0644 "${SOURCE_RIG}/${CONFIG_NAME}" "${TARGET_RIG}/${CONFIG_NAME}"
fi

# The registry and the repair spec record what has been published since the
# last install, so an existing installed copy always wins over the source.
for f in posts.json fixup-spec.json; do
  [[ -f "${SOURCE_RIG}/${f}" ]] || continue
  if [[ -e "${TARGET_RIG}/${f}" ]]; then
    echo "Kept the installed ${f}; it is not overwritten."
  else
    /usr/bin/install -m 0644 "${SOURCE_RIG}/${f}" "${TARGET_RIG}/${f}"
  fi
done

echo "Installed ${SKILL_NAME} (${SCOPE} scope): ${TARGET_DIR}"
echo
echo "Once per machine, before first use:"
echo "  cd ${TARGET_RIG} && npm install"
echo "  then log into Medium by hand in the dedicated Chrome window the skill launches."
echo
echo "Use it with /${SKILL_NAME} in a new Claude Code session."
