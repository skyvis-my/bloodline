#!/bin/sh
# Historical records can identify their original runtimes.
set -eu
cd "$(dirname "$0")/.."
files=$(git ls-files --cached --others --exclude-standard)
printf '%s\n' "$files" | while IFS= read -r path; do
    [ -f "$path" ] || continue
    case "$path" in
        *.py|*.pyi|*.pyw|*.pyc|*requirements*.txt|*requirements*.in|*poetry.lock|*pyproject.toml|*Pipfile|*uv.lock)
            echo "Unexpected interpreter source or manifest: $path" >&2
            exit 1 ;;
        tests/native_only.sh) ;;
        bloodline-cli|*.sh|*.blood|*.mjs|*.cjs|*package.json|.github/workflows/*.yml|.github/workflows/*.yaml|*Dockerfile)
            if grep -nEi '(^|[^[:alnum:]_])(python([23]([.][0-9]+)?)?|pip3?|uvicorn)([^[:alnum:]_]|$)' "$path"; then
                echo "Interpreter reference in $path" >&2
                exit 1
            else
                [ "$?" = 1 ] || exit 1
            fi ;;
    esac
done
