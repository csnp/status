"""Take one step's shell, or the shipped settings, out of cyberscore-health.yml.

The cases run what this prints, so they test the text that runs on GitHub and not a copy
of it. The same goes for the settings: a case that brought its own time limit would only
test its own time limit.

    extract.py <workflow> env         the job's env, as shell assignments
    extract.py <workflow> run <id>    the shell of the step with that id
    extract.py <workflow> if <id>     the condition of the step with that id
"""
import shlex
import sys

import yaml

workflow, want = sys.argv[1], sys.argv[2]
with open(workflow) as f:
    job = yaml.safe_load(f)["jobs"]["probe"]

if want == "env":
    for name, value in job["env"].items():
        print(f"{name}={shlex.quote(str(value))}")
else:
    step = next(s for s in job["steps"] if s.get("id") == sys.argv[3])
    sys.stdout.write(str(step.get(want, "")))
