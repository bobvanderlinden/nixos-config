"""Run with dbus-run-session and the Python interpreter from hypr-notify's shebang.

The daemon lives on a private bus. No desktop notifications are displayed.
"""
import asyncio
import os
from pathlib import Path
import signal
import sys
import unittest

from dbus_fast.aio import MessageBus
from dbus_fast import BusType, Message
from dbus_fast.service import ServiceInterface, method, signal as dbus_signal


class Notifications(ServiceInterface):
    def __init__(self):
        super().__init__("org.freedesktop.Notifications")
        self.created = asyncio.Queue()
        self.closed = asyncio.Queue()
        self.next_id = 100
        self.active = set()
        self.reply_gate = None

    @method()
    async def Notify(self, app: "s", replaces: "u", icon: "s", summary: "s", body: "s", actions: "as", hints: "a{sv}", timeout: "i") -> "u":
        if replaces in self.active:
            notification_id = replaces
        else:
            self.next_id += 1
            notification_id = self.next_id
            self.active.add(notification_id)
        await self.created.put((notification_id, actions, summary, body, replaces))
        if self.reply_gate is not None:
            await self.reply_gate.wait()
        return notification_id

    @method()
    async def CloseNotification(self, notification_id: "u"):
        await self.closed.put(notification_id)
        self.NotificationClosed(notification_id, 3)

    @dbus_signal()
    def ActionInvoked(self, notification_id, key) -> "us":
        return [notification_id, key]

    @dbus_signal()
    def NotificationClosed(self, notification_id, reason) -> "uu":
        self.active.discard(notification_id)
        return [notification_id, reason]


class NotificationActions(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.bus = await MessageBus(bus_type=BusType.SESSION).connect()
        reply = await self.bus.call(Message(destination="org.freedesktop.DBus", path="/org/freedesktop/DBus", interface="org.freedesktop.DBus", member="ListNames"))
        self.assertNotIn("org.freedesktop.Notifications", reply.body[0], "Use a private dbus-run-session")
        self.daemon = Notifications()
        self.bus.export("/org/freedesktop/Notifications", self.daemon)
        await self.bus.request_name("org.freedesktop.Notifications")
        self.children = []

    async def asyncTearDown(self):
        if self.daemon.reply_gate:
            self.daemon.reply_gate.set()
        for child in self.children:
            if child.returncode is None:
                child.stdin.close()
                try:
                    await asyncio.wait_for(child.wait(), 3)
                except TimeoutError:
                    child.kill()
                    await child.wait()
        await self.bus.release_name("org.freedesktop.Notifications")
        self.bus.disconnect()
        await self.bus.wait_for_disconnect()

    async def start_helper(self, window_address="", stdin_mode="--close-on-stdin"):
        environment = {**os.environ, "HYPR_WINDOW_ADDRESS": window_address, "PYTHONDONTWRITEBYTECODE": "1", "PYTHONPATH": str(Path("packages/hypr-notify/src").resolve())}
        child = await asyncio.create_subprocess_exec(
            sys.executable, "-c", """
import asyncio
import hypr_notify

async def ignore_window_events(*args, **kwargs):
    await asyncio.Future()

hypr_notify.watch_hyprland_focus = ignore_window_events
hypr_notify.subprocess.run = lambda *args, **kwargs: None
hypr_notify.main()
""",
            "--verbose", stdin_mode, "--print-action", "--action", "yes", "Yes", "--action", "no", "No", "Test", "Question?",
            env=environment, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
        )
        self.children.append(child)
        notification_id, actions, _, _, replaces = await asyncio.wait_for(self.daemon.created.get(), 3)
        self.assertEqual(replaces, 0)
        self.assertEqual(actions, ["default", "", "yes", "Yes", "no", "No"])
        return child, notification_id

    async def finished(self, child, *, focused=False):
        await asyncio.wait_for(child.wait(), 3)
        output, errors = await asyncio.gather(child.stdout.read(), child.stderr.read())
        self.assertEqual(child.returncode, 0, errors.decode())
        self.assertEqual(b"Focusing window" in errors, focused, errors.decode())
        return output.decode().strip()

    async def test_answer_button_returns_key_and_closes_notification(self):
        child, notification_id = await self.start_helper()
        self.daemon.ActionInvoked(notification_id, "no")
        self.assertEqual(await self.finished(child), "no")
        self.assertEqual(await self.daemon.closed.get(), notification_id)

    async def test_terminal_answer_closes_notification_without_returning_an_action(self):
        child, notification_id = await self.start_helper()
        child.stdin.close()
        self.assertEqual(await self.finished(child), "")
        self.assertEqual(await self.daemon.closed.get(), notification_id)

    async def test_cancellation_before_notify_reply_still_closes_the_notification(self):
        self.daemon.reply_gate = asyncio.Event()
        child, notification_id = await self.start_helper()
        child.stdin.close()
        self.daemon.reply_gate.set()
        self.assertEqual(await self.finished(child), "")
        self.assertEqual(await self.daemon.closed.get(), notification_id)

    async def test_updates_replace_the_notification_and_keep_its_action(self):
        child, notification_id = await self.start_helper(window_address="123", stdin_mode="--update-on-stdin")
        child.stdin.write(b'["Updated", "New content"]\n')
        updated_id, _, summary, body, replaces = await asyncio.wait_for(self.daemon.created.get(), 3)
        self.assertEqual((updated_id, summary, body, replaces), (notification_id, "Updated", "New content", notification_id))
        self.assertEqual(self.daemon.active, {notification_id})

        self.daemon.ActionInvoked(notification_id, "default")
        self.assertEqual(await self.finished(child, focused=True), "default")
        self.assertEqual(await self.daemon.closed.get(), notification_id)

    async def test_update_after_dismissal_creates_a_fresh_notification(self):
        child, notification_id = await self.start_helper(stdin_mode="--update-on-stdin")
        self.daemon.NotificationClosed(notification_id, 2)
        while b"Notification closed" not in await asyncio.wait_for(child.stderr.readline(), 3):
            self.assertIsNone(child.returncode)

        child.stdin.write(b'["Updated", ""]\n')
        updated_id, _, _, _, replaces = await asyncio.wait_for(self.daemon.created.get(), 3)
        self.assertEqual(replaces, 0)
        self.assertNotEqual(updated_id, notification_id)

        child.stdin.close()
        self.assertEqual(await self.finished(child), "")
        self.assertEqual(await self.daemon.closed.get(), updated_id)

    async def test_sigterm_closes_notification(self):
        child, notification_id = await self.start_helper()
        child.send_signal(signal.SIGTERM)
        self.assertEqual(await self.finished(child), "")
        self.assertEqual(await self.daemon.closed.get(), notification_id)

    async def test_desktop_dismissal_does_not_focus_window(self):
        child, notification_id = await self.start_helper(window_address="123")
        self.daemon.NotificationClosed(notification_id, 2)
        self.assertEqual(await self.finished(child), "")
        self.assertTrue(self.daemon.closed.empty())

    async def test_default_action_focuses_window(self):
        child, notification_id = await self.start_helper(window_address="123")
        self.daemon.ActionInvoked(notification_id, "default")
        self.assertEqual(await self.finished(child, focused=True), "default")

    async def test_no_window_does_not_exit_before_an_answer(self):
        child, notification_id = await self.start_helper()
        # A D-Bus round trip lets Notify and any immediate exit finish first.
        await self.bus.call(Message(destination="org.freedesktop.DBus", path="/org/freedesktop/DBus", interface="org.freedesktop.DBus", member="ListNames"))
        self.assertIsNone(child.returncode)
        self.daemon.ActionInvoked(notification_id, "yes")
        self.assertEqual(await self.finished(child), "yes")
        self.assertEqual(await self.daemon.closed.get(), notification_id)


if __name__ == "__main__":
    unittest.main()
