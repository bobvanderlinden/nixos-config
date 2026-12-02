import argparse
import json
import re
import subprocess
import sys
import time
from urllib.parse import unquote, urlsplit


READY_MESSAGES = (
    "Listening for events.",
    "Listening for events on a new subscription.",
)
CHECK_EVENTS = ",".join(
    (
        "com.github.pull_request.check_suite.status.changed.v1",
        "com.github.pull_request.head.changed.v1",
    )
)


REPO_PATH = re.compile(r"/([^/]+/[^/]+)(?:/actions/runs/([0-9]+)|/tree/(.+?))?/?")
DURATION_PART = re.compile(r"([0-9]+(?:\.[0-9]+)?)(h|m|s)")
DURATION_UNITS = {"h": 3600, "m": 60, "s": 1}


def actions_url_target(value):
    try:
        url = urlsplit(value)
        match = REPO_PATH.fullmatch(url.path)
        if url.scheme in ("http", "https") and url.hostname and match:
            repository, run_id, branch = match.groups()
            return f"{url.hostname}/{repository}", run_id, unquote(branch) if branch else None
    except ValueError:
        pass
    return None


def run_timeout(value):
    if re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", value):
        return float(value)
    parts = DURATION_PART.findall(value)
    if parts and "".join(number + unit for number, unit in parts) == value:
        return sum(float(number) * DURATION_UNITS[unit] for number, unit in parts)
    raise ValueError("expected seconds or a duration such as 30s or 1h30m")


def latest_run_id(repo, branch):
    if branch is None:
        command = ["gh", "repo", "view", "--json", "defaultBranchRef", "--", repo]
        default_branch = json.loads(subprocess.check_output(command, text=True))["defaultBranchRef"]
        if not default_branch:
            print(f"Repository {repo} has no default branch.", file=sys.stderr)
            return None
        branch = default_branch["name"]

    command = ["gh", "run", "list", f"--branch={branch}", "--limit", "1", "--json", "databaseId"]
    if repo:
        command.extend(["--repo", repo])
    runs = json.loads(subprocess.check_output(command, text=True))
    if not runs:
        print(f"No workflow runs found for branch {branch}.", file=sys.stderr)
        return None
    return str(runs[0]["databaseId"])


def wait_for_run(run_id, repo, timeout):
    command = ["gh", "run", "view", run_id, "--json", "workflowName,status,conclusion,url"]
    if repo:
        command.extend(["--repo", repo])
    deadline = time.monotonic() + timeout
    try:
        while (remaining := deadline - time.monotonic()) > 0:
            run = json.loads(subprocess.check_output(command, text=True, timeout=remaining))
            if run["status"] == "completed":
                print(f'{run["workflowName"]}\t{run["conclusion"]}\t{run["url"]}')
                return int(run["conclusion"] != "success")
            time.sleep(max(0, min(3, deadline - time.monotonic())))
    except subprocess.TimeoutExpired:
        pass
    print(f"Timed out waiting for workflow run {run_id}.", file=sys.stderr)
    return 8


def pull_request_url(args):
    command = ["gh", "pr", "view", "--json", "url", "--jq", ".url"]
    if args.repo:
        command.extend(["--repo", args.repo])
    if args.pull_request:
        command.extend(["--", args.pull_request])
    return subprocess.check_output(command, text=True).strip()


def read_checks(url, required):
    command = ["gh", "pr", "checks", url, "--json", "workflow,name,state,bucket,link"]
    if required:
        command.append("--required")
    return json.loads(subprocess.check_output(command, text=True))


def pending(checks):
    return any(check["bucket"] == "pending" for check in checks)


def print_results(checks):
    print("WORKFLOW\tCHECK\tSTATE\tLINK")
    for check in checks:
        print(check["workflow"], check["name"], check["state"], check["link"], sep="\t")


def wait_for_checks(args):
    url = pull_request_url(args)
    checks = read_checks(url, args.required)
    stream_status = 0

    if pending(checks):
        with subprocess.Popen(
            [
                "gh", "event", "listen", "--resource", url, "--event", CHECK_EVENTS,
                "--follow", "--timeout", args.timeout,
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        ) as listener:
            try:
                # Events are not replayed. Read checks on every attach, including reconnects.
                for line in listener.stdout:
                    is_event = line.startswith("{")
                    if not is_event:
                        print(line, end="", file=sys.stderr)
                    if is_event or line.rstrip() in READY_MESSAGES:
                        checks = read_checks(url, args.required)
                        if not pending(checks):
                            break
                else:
                    stream_status = listener.wait()
                    checks = read_checks(url, args.required)
            finally:
                if listener.poll() is None:
                    listener.terminate()

    print_results(checks)
    if pending(checks):
        return stream_status or 8
    return int(any(check["bucket"] == "fail" for check in checks))


def main():
    parser = argparse.ArgumentParser(
        prog="gh wait-ci", description="Wait for pull request checks or a GitHub Actions workflow run."
    )
    parser.add_argument(
        "pull_request", nargs="?", metavar="target",
        help="PR number or branch, or a PR, workflow run, branch, or repository URL (default: current PR)",
    )
    selector = parser.add_mutually_exclusive_group()
    selector.add_argument("--run", metavar="ID", help="Wait for a workflow run by ID instead of a PR")
    selector.add_argument("--branch", metavar="NAME", help="Wait for the latest workflow run on this branch")
    parser.add_argument(
        "--repo", "-R", metavar="[HOST/]OWNER/REPO",
        help="Select a repository. Without a target, wait for the latest run on its default branch.",
    )
    parser.add_argument("--required", action="store_true", help="Only wait for and show required PR checks")
    parser.add_argument("--timeout", default="1h", help="Wait timeout (default: 1h)")
    args = parser.parse_args()
    if args.pull_request is not None and (args.run is not None or args.branch is not None):
        parser.error("--run and --branch cannot be combined with a positional target")
    repo, run_id, branch = args.repo, args.run, args.branch
    url_target = actions_url_target(args.pull_request) if args.pull_request else None
    if url_target:
        repo, run_id, branch = url_target
    if run_id is not None and not re.fullmatch(r"[0-9]+", run_id):
        parser.error("--run requires a numeric workflow run ID")
    repo_only = repo is not None and (url_target is not None or args.pull_request is None)
    select_latest = run_id is None and (branch is not None or repo_only)
    if run_id is not None or select_latest:
        if args.required:
            parser.error("--required only applies to pull request checks")
        try:
            timeout = run_timeout(args.timeout)
        except ValueError as error:
            parser.error(f"--timeout: {error}")
    try:
        if select_latest:
            run_id = latest_run_id(repo, branch)
            if run_id is None:
                return 1
        if run_id is not None:
            return wait_for_run(run_id, repo, timeout)
        return wait_for_checks(args)
    except subprocess.CalledProcessError as error:
        return error.returncode
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
