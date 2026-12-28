"""Exercise the installed checker on copies of a freshly generated Critical app."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

checker = Path(__file__).resolve().with_name("verify_contract.py")


def verify(folder, case, expected):
    for flags in ([], ["-O"]):
        run = subprocess.run([sys.executable, *flags, str(checker), "critical"],
                             cwd=folder, capture_output=True, text=True)
        if run.returncode != expected or "Traceback" in run.stderr:
            raise SystemExit(f"{case} {flags} returned {run.returncode}\n{run.stdout}{run.stderr}")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for name in ("routes.txt", "policy.json", "openapi.json"):
            shutil.copy(name, folder)
        shutil.copytree("sql", folder / "sql")
        verify(folder, "generated contract", 0)
        policy = folder / "policy.json"
        original = policy.read_text()
        policy.write_text(original.replace("{", '{"ok":true,', 1))
        verify(folder, "duplicate policy key", 1)
        changed = json.loads(original)
        post_row = next(row for row in changed["operations"] if row["method"] == "POST")
        post_row["guarded"] = False
        policy.write_text(json.dumps(changed))
        verify(folder, "guard disagrees with verdict", 1)
        policy.write_text(original)
        for case in ("permission", "success schema", "input schema"):
            spec = json.loads(Path("openapi.json").read_text())
            post = spec["paths"]["/projects/{id}/archive"]["post"]
            if case == "permission":
                post["x-critical-permission"] = "project.restore"
            elif case == "input schema":
                del post["parameters"][2]["schema"]["pattern"]
            else:
                schema = post["responses"]["200"]["content"]["text/plain"]["schema"]
                schema["properties"] = {"subject": {"type": "string"}}
            (folder / "openapi.json").write_text(json.dumps(spec))
            verify(folder, case, 1)
        state_cases = ("state body limit", "state body open", "state archived type",
                       "state archived optional", "state 200 media type",
                       "state 200 result open", "state 200 result extra")
        for case in state_cases:
            spec = json.loads(Path("openapi.json").read_text())
            state = spec["paths"]["/projects/{id}/state"]["post"]
            input_schema = state["requestBody"]["content"]["application/json"]["schema"]
            result_schema = state["responses"]["200"]["content"]["application/json"]["schema"]
            if case == "state body limit":
                state["x-bloodline-max-body"] = 257
            elif case == "state body open":
                input_schema["additionalProperties"] = True
            elif case == "state archived type":
                input_schema["properties"]["archived"] = {"type": "string"}
            elif case == "state archived optional":
                del input_schema["required"]
            elif case == "state 200 media type":
                projected = state["responses"]["200"]["content"].pop("application/json")
                state["responses"]["200"]["content"]["text/plain"] = projected
            elif case == "state 200 result open":
                result_schema["properties"]["result"] = {"type": "string"}
            else:
                result_schema["additionalProperties"] = True
            (folder / "openapi.json").write_text(json.dumps(spec))
            verify(folder, case, 1)
        shutil.copy("openapi.json", folder)
        verify(folder, "restored contract", 0)
    print("Critical contract mutations rejected in normal and optimized Python")


if __name__ == "__main__":
    main()
