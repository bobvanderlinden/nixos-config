import argparse
import json
import subprocess
import sys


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
        prog="gh wait-ci", description="Wait for GitHub pull request checks and print their final states."
    )
    parser.add_argument("pull_request", nargs="?", help="PR number, URL, or branch (default: current branch)")
    parser.add_argument("--repo", "-R", help="Select another repository by OWNER/REPO")
    parser.add_argument("--required", action="store_true", help="Only wait for and show required checks")
    parser.add_argument("--timeout", default="1h", help="Event stream timeout (default: 1h)")
    try:
        return wait_for_checks(parser.parse_args())
    except subprocess.CalledProcessError as error:
        return error.returncode
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
