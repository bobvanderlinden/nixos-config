"""
Sends a persistent desktop notification with an action to focus the originating
Hyprland window. Automatically dismisses the notification when the window is
focused.

Usage: hypr-notify [--app-name NAME] [--bell] [--replace-id ID] SUMMARY [BODY]
"""

import argparse
import asyncio
import enum
import json
import os
import signal
import subprocess
import sys

from dbus_fast.aio import MessageBus
from dbus_fast import BusType, Message, MessageType, Variant


class WindowEvent(enum.Enum):
    FOCUSED = "focused"
    CLOSED = "closed"


NOTIFICATIONS_BUS = "org.freedesktop.Notifications"
NOTIFICATIONS_PATH = "/org/freedesktop/Notifications"
NOTIFICATIONS_IFACE = "org.freedesktop.Notifications"


async def send_notification(
    bus: MessageBus,
    *,
    app_name: str,
    replaces_id: int,
    summary: str,
    body: str,
    window_address: str,
    actions: list[str] | None = None,
) -> int:
    """Send a notification and return its ID."""
    reply = await bus.call(
        Message(
            destination=NOTIFICATIONS_BUS,
            path=NOTIFICATIONS_PATH,
            interface=NOTIFICATIONS_IFACE,
            member="Notify",
            signature="susssasa{sv}i",
            body=[
                app_name,
                replaces_id,
                "",  # app_icon
                summary,
                body,
                ["default", "", *(actions or [])],
                (
                    {"x-hyprland-window-address": Variant("s", window_address)}
                    if window_address
                    else {}
                ),
                0,  # expire_timeout: 0 = never expire
            ],
        )
    )
    notification_id = reply.body[0]
    return notification_id


async def close_notification(bus: MessageBus, notification_id: int) -> None:
    """Close a notification by ID."""
    await bus.call(
        Message(
            destination=NOTIFICATIONS_BUS,
            path=NOTIFICATIONS_PATH,
            interface=NOTIFICATIONS_IFACE,
            member="CloseNotification",
            signature="u",
            body=[notification_id],
        )
    )


async def watch_hyprland_focus(
    window_address: str, *, verbose: bool = False
) -> WindowEvent:
    """Watch until the given window is focused or closed. Returns which happened."""
    instance_signature = os.environ["HYPRLAND_INSTANCE_SIGNATURE"]
    runtime_dir = os.environ["XDG_RUNTIME_DIR"]
    socket_path = f"{runtime_dir}/hypr/{instance_signature}/.socket2.sock"

    if verbose:
        print(
            f"Watching socket {socket_path} for window {window_address}",
            file=sys.stderr,
        )

    reader, writer = await asyncio.open_unix_connection(socket_path)
    try:
        while True:
            line = await reader.readline()
            if not line:
                if verbose:
                    print("End of event stream", file=sys.stderr)
                break
            decoded = line.decode(errors="replace").strip()
            event, _, data = decoded.partition(">>")
            if verbose:
                print(f"Event: {event} data: {data}", file=sys.stderr)
            if event == "activewindowv2" and data == window_address:
                return WindowEvent.FOCUSED
            if event == "closewindow" and data == window_address:
                return WindowEvent.CLOSED
    finally:
        writer.close()

    return WindowEvent.CLOSED


async def open_stdin() -> tuple[asyncio.StreamReader, asyncio.ReadTransport]:
    reader = asyncio.StreamReader()
    transport, _ = await asyncio.get_running_loop().connect_read_pipe(
        lambda: asyncio.StreamReaderProtocol(reader), sys.stdin
    )
    return reader, transport


async def watch_stdin_close() -> None:
    """Wait for the caller to close its pipe without blocking the event loop."""
    reader, transport = await open_stdin()
    try:
        await reader.read()
    finally:
        transport.close()


async def _main() -> None:
    parser = argparse.ArgumentParser(description="Send a Hyprland-aware notification")
    parser.add_argument("--app-name", default="hypr-notify")
    parser.add_argument("--bell", action="store_true")
    parser.add_argument("--replace-id", type=int, default=0)
    parser.add_argument(
        "--window-address",
        default=os.environ.get("HYPR_WINDOW_ADDRESS", ""),
        help="Hyprland window address to track (default: $HYPR_WINDOW_ADDRESS)",
    )
    parser.add_argument(
        "--verbose", action="store_true", help="Print diagnostic output to stderr"
    )
    parser.add_argument(
        "--action", nargs=2, action="append", default=[], metavar=("KEY", "LABEL"),
        help="Add an answer button (repeatable)",
    )
    parser.add_argument(
        "--print-action", action="store_true",
        help="Print the selected action key to stdout",
    )
    stdin_mode = parser.add_mutually_exclusive_group()
    stdin_mode.add_argument(
        "--close-on-stdin", action="store_true",
        help="Close the notification when the caller closes stdin",
    )
    stdin_mode.add_argument(
        "--update-on-stdin", action="store_true",
        help="Replace the notification for each JSON [summary, body] line; close it on EOF",
    )
    parser.add_argument("summary")
    parser.add_argument("body", nargs="?", default="")
    args = parser.parse_args()
    action_keys = [key for key, _label in args.action]
    if "default" in action_keys or len(set(action_keys)) != len(action_keys):
        parser.error("Action keys must be unique and cannot be 'default'")

    window_address = args.window_address.removeprefix("0x")

    if args.bell:
        sys.stderr.write("\a")
        sys.stderr.flush()

    bus = await MessageBus(bus_type=BusType.SESSION).connect()

    # Subscribe to ActionInvoked and NotificationClosed signals before sending.
    action_event: asyncio.Event = asyncio.Event()
    invoked_action: list[str] = []

    def on_action_invoked(message_notification_id: int, action_key: str) -> None:
        if message_notification_id == notification_id:
            if args.verbose:
                print(f"Action invoked: {action_key}", file=sys.stderr)
            invoked_action.append(action_key)
            action_event.set()

    def on_notification_closed(message_notification_id: int, reason: int) -> None:
        nonlocal notification_id
        if message_notification_id == notification_id:
            if args.verbose:
                print(f"Notification closed, reason: {reason}", file=sys.stderr)
            notification_id = 0
            if not args.update_on_stdin:
                action_event.set()  # unblock waiter if closed without action

    notification_id = 0
    sending = False
    pending_signals: list[Message] = []

    def handle_message(message: Message) -> None:
        if message.message_type != MessageType.SIGNAL or message.interface != NOTIFICATIONS_IFACE:
            return
        if message.member not in ("ActionInvoked", "NotificationClosed"):
            return
        # The daemon can emit a signal before its Notify reply reaches us.
        if sending:
            pending_signals.append(message)
        elif message.member == "ActionInvoked":
            on_action_invoked(*message.body)
        else:
            on_notification_closed(*message.body)

    bus.add_message_handler(handle_message)

    # Subscribe to signals from the notifications service.
    await bus.call(
        Message(
            destination="org.freedesktop.DBus",
            path="/org/freedesktop/DBus",
            interface="org.freedesktop.DBus",
            member="AddMatch",
            signature="s",
            body=[
                f"type='signal',"
                f"sender='{NOTIFICATIONS_BUS}',"
                f"interface='{NOTIFICATIONS_IFACE}'"
            ],
        )
    )

    stopped = asyncio.Event()
    loop = asyncio.get_running_loop()
    for termination_signal in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(termination_signal, stopped.set)

    async def stdin_watcher() -> None:
        await watch_stdin_close()
        stopped.set()

    async def notify(replaces_id: int, summary: str, body: str) -> None:
        nonlocal notification_id, sending
        sending = True
        try:
            notification_id = await send_notification(
                bus,
                app_name=args.app_name,
                replaces_id=replaces_id,
                summary=summary,
                body=body,
                window_address=window_address,
                actions=[item for pair in args.action for item in pair],
            )
            if args.verbose:
                print(f"Sent notification with id {notification_id}", file=sys.stderr)
        finally:
            sending = False
            for message in pending_signals:
                handle_message(message)
            pending_signals.clear()

    tasks = []
    if args.close_on_stdin:
        tasks.append(asyncio.create_task(stdin_watcher()))
    transport = None
    read_task = None
    try:
        # Do not cancel Notify on EOF: first obtain its ID, then close it.
        await notify(args.replace_id, args.summary, args.body)

        tasks.extend([
            asyncio.create_task(action_event.wait()),
            asyncio.create_task(stopped.wait()),
        ])
        if window_address:
            tasks.append(asyncio.create_task(watch_hyprland_focus(window_address, verbose=args.verbose)))
        if args.update_on_stdin:
            reader, transport = await open_stdin()
            while not any(task.done() for task in tasks):
                read_task = asyncio.create_task(reader.readline())
                done, _ = await asyncio.wait([*tasks, read_task], return_when=asyncio.FIRST_COMPLETED)
                if done != {read_task}:
                    break
                line = read_task.result()
                if not line:
                    break
                update = json.loads(line)
                if not isinstance(update, list) or len(update) != 2 or not all(isinstance(value, str) for value in update):
                    parser.error("Expected a JSON [summary, body] line on stdin")
                await notify(notification_id, *update)
        else:
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    finally:
        if read_task is not None:
            tasks.append(read_task)
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        if transport is not None:
            transport.close()
        if notification_id:
            await close_notification(bus, notification_id)
        bus.disconnect()
        for termination_signal in (signal.SIGTERM, signal.SIGINT):
            loop.remove_signal_handler(termination_signal)

    if invoked_action and args.print_action:
        print(invoked_action[0], flush=True)

    # Only clicking the notification body requests focus.
    if window_address and invoked_action and invoked_action[0] == "default":
        if args.verbose:
            print(f"Focusing window {window_address}", file=sys.stderr)
        subprocess.run(  # noqa: S603
            [
                "hyprctl",
                "dispatch",
                f'hl.dsp.focus({{ window = "address:0x{window_address}" }})',
            ],
            check=False,
        )


def main() -> None:
    asyncio.run(_main())
