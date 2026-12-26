# Question list sharing uses claimable links and snapshots

Status: open again. List sharing is off in the app for 1.0 (`TTB/App/ListSharing.swift`) and will be rebuilt, because it never became what the owner wanted (2026-12-25).

Question list sharing uses reusable, capped share links that recipients claim with permanent accounts. The shared question set and any included answers are snapshotted when the owner shares, and recipient replies are explicit latest-only snapshots. We chose this over username invites, public links, and live answer sharing because it keeps sharing ergonomic while avoiding silent answer changes, recipient-to-recipient visibility, and broad public access.
