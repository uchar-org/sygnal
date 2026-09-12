#!/usr/bin/env python3
#!/usr/bin/env python3
# Copyright (c) 2026 lambdajon <lambdajon42@gmail.com>
# SPDX-License-Identifier: GPL-3.0-or-later
#
# The APNS payload logic in this file is adapted from sygnal-py
# (https://github.com/matrix-org/sygnal), copyright The Matrix.org Foundation C.I.C.,
# licensed under the Apache License, Version 2.0.

import json
from pathlib import Path

SEND_BADGE_COUNTS = True
MAX_FIELD_LEN = 1024


def clip(s):
    return s[:MAX_FIELD_LEN] if s else s


def build_loc_key(n, from_display, room_display):
    t = n.get("type")
    if t is None:
        return None, None
    if t in ("m.room.message", "m.room.encrypted"):
        return msg_loc_key(n, from_display, room_display)
    elif t == "m.call.invite":
        return call_loc_key(n, from_display)
    elif t == "m.room.member":
        return member_loc_key(n, from_display)
    else:
        return "MSG_FROM_USER", [from_display]


def msg_loc_key(n, from_display, room_display):
    content = n.get("content") or {}
    msgtype = content.get("msgtype")
    body_raw = content.get("body")
    body = clip(body_raw) if body_raw else None
    is_image = msgtype == "m.image"
    content_display = None if msgtype == "m.emote" else body
    action_display = body if msgtype == "m.emote" else None

    if room_display and is_image:
        args = (
            [from_display]
            + ([content_display] if content_display else [])
            + [room_display]
        )
        return "IMAGE_FROM_USER_IN_ROOM", args
    elif room_display and content_display:
        return "MSG_FROM_USER_IN_ROOM_WITH_CONTENT", [
            from_display,
            room_display,
            content_display,
        ]
    elif room_display and action_display:
        return "ACTION_FROM_USER_IN_ROOM", [room_display, from_display, action_display]
    elif room_display:
        return "MSG_FROM_USER_IN_ROOM", [from_display, room_display]
    elif is_image:
        args = [from_display] + ([content_display] if content_display else [])
        return "IMAGE_FROM_USER", args
    elif content_display:
        return "MSG_FROM_USER_WITH_CONTENT", [from_display, content_display]
    elif action_display:
        return "ACTION_FROM_USER", [from_display, action_display]
    else:
        return "MSG_FROM_USER", [from_display]


def call_loc_key(n, from_display):
    content = n.get("content") or {}
    offer = content.get("offer") or {}
    sdp = offer.get("sdp", "")
    is_video = "m=video" in sdp
    key = "VIDEO_CALL_FROM_USER" if is_video else "VOICE_CALL_FROM_USER"
    return key, [from_display]


def member_loc_key(n, from_display):
    if n.get("user_is_target") and n.get("membership") == "invite":
        room = clip(n.get("room_name") or n.get("room_alias"))
        if room:
            return "USER_INVITE_TO_NAMED_ROOM", [from_display, room]
        else:
            return "USER_INVITE_TO_CHAT", [from_display]
    return None, None


def get_payload_event_id_only(n, default_payload, send_badge_counts):
    result = dict(default_payload) if default_payload else {}
    if n.get("room_id"):
        result["room_id"] = n["room_id"]
    if n.get("event_id"):
        result["event_id"] = n["event_id"]
    if send_badge_counts:
        counts = n.get("counts") or {}
        if counts.get("unread") is not None:
            result["unread_count"] = counts["unread"]
        if counts.get("missed_calls") is not None:
            result["missed_calls"] = counts["missed_calls"]
    return result


def get_payload_full(n, device_data, default_payload, send_badge_counts):
    has_data = n.get("type") is not None and device_data is not None
    base = dict(default_payload) if (has_data and default_payload) else {}

    sender_display = n.get("sender_display_name") or n.get("sender") or " "
    from_display = clip(sender_display)
    room_raw = n.get("room_name") or n.get("room_alias")
    room_display = clip(room_raw) if room_raw else None

    loc_key, loc_args = build_loc_key(n, from_display, room_display)

    counts = n.get("counts") or {}
    if send_badge_counts:
        u = counts.get("unread")
        m = counts.get("missed_calls")
        badge = None if (u is None and m is None) else (u or 0) + (m or 0)
    else:
        badge = None

    if loc_key is None and badge is None:
        return None

    base_aps = {}
    if default_payload and isinstance(default_payload.get("aps"), dict):
        base_aps = dict(default_payload["aps"])

    aps = dict(base_aps)
    if loc_key:
        alert = {"loc-key": loc_key}
        if loc_args:
            alert["loc-args"] = loc_args
        aps["alert"] = alert
    if badge is not None:
        aps["badge"] = badge

    result = {k: v for k, v in base.items() if k != "aps"}
    result["aps"] = aps
    if loc_key:
        if n.get("room_id"):
            result["room_id"] = n["room_id"]
        if n.get("event_id"):
            result["event_id"] = n["event_id"]
    return result


def build_payload(n, device_data, send_badge_counts=True):
    default_payload = device_data.get("default_payload") if device_data else None
    device_format = device_data.get("format") if device_data else None
    is_event_id_only = n.get("event_id") and (
        not n.get("type") or device_format == "event_id_only"
    )
    if is_event_id_only:
        return get_payload_event_id_only(n, default_payload, send_badge_counts)
    else:
        return get_payload_full(n, device_data, default_payload, send_badge_counts)


def main():
    base = Path(__file__).parent
    requests_dir = base / "requests"
    outputs_dir = base / "outputs"
    outputs_dir.mkdir(exist_ok=True)

    files = sorted(requests_dir.glob("*.json"))
    if not files:
        print("No request files found in", requests_dir)
        return

    for req_file in files:
        with open(req_file) as f:
            notif = json.load(f)

        devices = notif.get("devices", [])
        device = devices[0] if devices else {}
        device_data = device.get("data")

        payload = build_payload(notif, device_data, SEND_BADGE_COUNTS)

        out_file = outputs_dir / req_file.name
        with open(out_file, "w") as f:
            json.dump(payload, f, indent=2, sort_keys=True)
            f.write("\n")

        status = "SUPPRESSED" if payload is None else "OK"
        print(f"{status:12} {req_file.name}")


if __name__ == "__main__":
    main()
