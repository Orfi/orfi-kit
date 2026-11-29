#!/bin/bash
# Adapter: runs a shared orfi-kit Claude hook script for Copilot CLI or Codex.
# Bash twin of orfi-kit-run-conventions.ps1 for Linux/macOS (and Git Bash).
# Normalizes the platform's tool payload to Claude's shape (tool_input.file_path),
# runs ~/.claude/hooks/orfi-kit-<hook>.sh, and wraps plain-text output as the
# platform's additionalContext JSON. JSON output passes through unchanged.
# Advisory: always exits 0 and never blocks a tool call. Needs only bash, sed, awk.
# Usage: orfi-kit-run-conventions.sh <load-csharp-conventions|load-cpp-conventions> <copilot|codex>

HOOK="$1"
PLATFORM="$2"
[ -z "$HOOK" ] || [ -z "$PLATFORM" ] && exit 0

PAYLOAD="$(cat 2>/dev/null || true)"
[ -z "$PAYLOAD" ] && exit 0
FLAT="$(printf '%s' "$PAYLOAD" | tr -d '\n')"

# Resolve the target file from any of the known payload shapes.
FILE="$(printf '%s' "$FLAT" | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
[ -z "$FILE" ] && FILE="$(printf '%s' "$FLAT" | sed -n 's/.*\\"path\\"[[:space:]]*:[[:space:]]*\\"\([^"\\]*\)\\".*/\1/p')"
[ -z "$FILE" ] && FILE="$(printf '%s' "$FLAT" | sed -n 's/.*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
[ -z "$FILE" ] && FILE="$(printf '%s' "$PAYLOAD" | sed -n 's/.*\*\*\* \(Update\|Add\) File:[[:space:]]*\([^"\\[:space:]]*\).*/\2/p' | head -n 1)"
[ -z "$FILE" ] && exit 0
FILE="$(printf '%s' "$FILE" | sed 's#\\\\#/#g; s#\\#/#g')"

case "$HOOK" in
  load-csharp-conventions) case "$FILE" in *.cs) ;; *) exit 0 ;; esac ;;
  load-cpp-conventions) case "$FILE" in *.cpp|*.hpp|*.h|*.hh|*.hxx|*.cc|*.cxx|*.inl) ;; *) exit 0 ;; esac ;;
  *) exit 0 ;;
esac

case "$FILE" in
  /*|[A-Za-z]:/*) ;;
  *)
    CWD="$(printf '%s' "$FLAT" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed 's#\\\\#/#g')"
    [ -n "$CWD" ] && FILE="$CWD/$FILE"
    ;;
esac

SCRIPT="$(dirname "$0")/orfi-kit-$HOOK.sh"
[ -f "$SCRIPT" ] || SCRIPT="$HOME/.claude/hooks/orfi-kit-$HOOK.sh"
[ -f "$SCRIPT" ] || exit 0

CLAUDE_PAYLOAD="{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$FILE\"}}"
OUT="$(printf '%s' "$CLAUDE_PAYLOAD" | ORFI_HOOK_PLATFORM="$PLATFORM" bash "$SCRIPT" 2>/dev/null)"

case "$OUT" in
  \{*) printf '%s' "$OUT"; exit 0 ;;
esac

RULES=""
if [ "$HOOK" = "load-csharp-conventions" ]; then
  RULES='[ORFI C# XML DOCS - write them now, in this edit (/orfi-kit-xml-docs)]
- Every public, protected and static member you add or touch gets a /// block. Private: never. Internal: optional.
- Methods: <summary>, <param> per parameter, <returns> if non-void, <exception> if it throws.
  Constructors: <summary> + <param>. Classes/records/interfaces/properties/events: <summary>. Enums: <summary> on the enum and every member.
- Formal third-person present tense ("Resolves...", "Gets..."). No I/we/you, no narrative, ticket or changelog notes.
- Skip tests, *.g.cs, *.designer.cs, Migrations. Never suppress CS1591.'
fi
if [ "$HOOK" = "load-cpp-conventions" ]; then
  case "$FILE" in
    *.h|*.hpp|*.hh|*.hxx)
      RULES='[ORFI C++ DOXYGEN - write them now, in this header edit (/orfi-kit-doxygen-docs)]
- Every public, protected and static member, and every namespace-scope class, struct, enum, template and free function you add or touch in a header gets a Doxygen block (/** */ or ///). Private: never. .cpp files: not required.
- Functions: @brief, @param per parameter, @return if non-void, @throws if it throws. Types: @brief. Enums: @brief on the enum and every enumerator.
- Formal third-person present tense. No I/we/you, no narrative, ticket or changelog notes.'
      ;;
  esac
fi

if [ -n "$RULES" ]; then
  if [ -n "$OUT" ]; then OUT="$OUT

$RULES"; else OUT="$RULES"; fi
fi
[ -z "$OUT" ] && exit 0

ESCAPED="$(printf '%s' "$OUT" | awk 'BEGIN{ORS=""} {gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/,"\\t"); gsub(/\r/,""); if (NR>1) printf "\\n"; print}')"

if [ "$PLATFORM" = "codex" ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}' "$ESCAPED"
else
  printf '{"additionalContext":"%s"}' "$ESCAPED"
fi
exit 0
