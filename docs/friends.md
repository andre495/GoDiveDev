# Friends

Connect with other GoDive divers using a **QR code** or **shareable link** — there is no public people search.

## Add a friend

1. Open **Profile → menu (☰)** and tap **Invite a buddy** at the bottom (QR icon), **or** open **Buddies** and tap the **QR** button.
2. Show the code, or use **Share link** / **Copy link**.
3. Your friend scans the QR code or opens the link on their phone (signed in with Apple). Links use **`https://links.godiveios.com/invite/…`** and open the GoDive app when it’s installed.
4. They confirm **Connect**. GoDive then opens **Logbook** on that friend’s **profile** page (header media, name, shared dive count).

The **Buddies** title uses the same collapsible large-title header as Settings and Certifications.

Invites expire after **24 hours**. Create a new QR or link anytime from the Profile menu or the Buddies list.

## When someone accepts your invite

If you shared a QR code or link and notifications are allowed for GoDive, you get a push when they tap **Connect** — for example, *"Alex accepted your invite."* Tap the notification to open your **Buddies** list in the Logbook tab.

You need to be signed in with Apple (Firebase social sign-in) and allow notifications when iOS asks. If you decline notifications, friends still connect; you just won’t get the alert.

## When a buddy shares new activities

If notifications are allowed, you also get a push when someone in your friend network shares **new** dives or snorkels — for example, *"Alex logged a new dive."* Activities that were already shared (already visible in Buddy Feed) do not notify again after your buddy reinstalls or rebuilds the app. The Home **Notifications** list keeps each activity’s original share time after rebuilds (it does not jump everything to “just now”). When a buddy shares several **new** activities at once (like a batch import), they arrive as **one** notification: *"Alex shared 5 new activities."*

If they **tag you** on a shared activity, the push uses that wording instead — for example, *"Alex tagged you in a new dive."* When several shared activities in one batch tag you, you get *"Alex tagged you in 5 new activities."*

Tap the notification to open that shared activity (the most recent one when several were shared). GoDive loads Buddy Feed data first so the activity is ready, then opens it — going back returns you to the feed. You are only notified the first time an activity is shared; edits and re-shares of the same activity don’t alert you again.

You can turn these alerts off (and back on) with **Settings → Buddy activity notifications** — the invite-accepted push above is not affected by that toggle.

## When a buddy shares a trip

If a friend adds you as a GoDive buddy on one of their trips and chooses to share it, you get a push and a Home **Notifications** row. Opening it shows a copy of that trip in your planner. **Accept** keeps it; **Decline** removes your copy (their trip is unchanged). They stay the owner of the trip name, dates, countries, and planned dive sites — when they update those details, your copy stays in sync. See [Trips & buddies](trips-and-buddies.md).

## What friends can see

Once connected, open a friend from **Buddies** to browse their **shared dives** (tap their row — friends show a badge on the avatar).

By default (when **Share activities with buddies** is on in Settings), buddies can see dive and snorkel details such as site, date, depth, duration, conditions, tags, and marine life (shown with Field Guide common names). **Notes** and **photos** stay private unless you turn on those Settings toggles. When **Share media with buddies** is on, buddies see thumbnails quickly in **Buddy Feed**, then photos (up to 20 per activity; large ones are reduced until they fit) and short video clips (up to 10, 30 seconds each) when they open the activity.

### Publishing a new activity

New activities start **local only** — nothing is shared automatically when you import or log them. Take your time to tag marine life, add notes, and pick photos first. If you have buddies in your network, a bright blue **Share with Buddies?** banner sits just above the details sheet on the map (visible when the sheet is expanded). It notes that you can change sharing anytime from the **⋯** menu, with:

- **Share** — publish the activity to your buddy network. Buddies see it in their **Buddy Feed** and get a notification.
- **Dismiss (×)** — hide the banner. The activity stays private on your devices. You can still share it later from **Activity Settings** (⋯ menu).

Opening **Activity Settings** also dismisses the banner for that activity. The banner hides when you collapse the sheet and comes back when you expand it again (until you dismiss it or open settings).

### Per-activity sharing

On any **owned** dive or snorkel, tap the **⋯** button (top right) to open **Activity Settings** for that activity only:

- **Share activity with buddies** — include or exclude this entry from your buddy network (Settings must still have **Share activities with buddies** on).
- **Share media with buddies** — turn media on for this activity and choose which photos/videos to include in a checkbox grid.
- **Share private notes with buddies** — include your private activity notes for buddies on this entry.
- **Status** — **Upload in progress: 2/8 complete** while publishing (finished media items out of the set), with a light blue bar that fills as the bytes upload (no percent label). An **Activity / Media / Private Notes** checklist (**Shared**, **Uploading**, **Failed**, or **Off**). If an upload stops making progress, the banner switches to **Upload failed: 2/8 complete** with **Retry**, which continues only the photos and videos that did not finish. The Media row reads **Failed**. If a full photo or video never finishes and that upload has stopped, you also get a notification: **Your media on Tori's Reef, Dec 10, 2026 did not upload. Tap to view status** (that activity’s site and date). The same row appears in Home **Notifications**. Tap either one to open **Activity Settings** and retry. Failures that were already stuck before this row existed stay on the notification only. Leaving GoDive during a share you just started keeps that upload going, and the system shows the same count. Dismissing that progress hides it and the upload keeps going. Tap it to open Activity Settings. Clips that were only interrupted continue the next time you open GoDive, or when Wi-Fi returns. **Retry** is for a clip that failed on its own.
- **Source & import** — on a dive, read-only source, source dive ID, and import format, just above delete.
- **Delete dive** / **Delete snorkel** — pinned at the bottom of the sheet.

Per-activity choices override the global defaults for that entry once you change them in **Activity Settings**. New activities snapshot your media and notes defaults when created but always start unshared until you publish them (see **Publishing a new activity** above); changing Settings later does not alter activities you already have (unless you edit them in **Activity Settings**). Turning sharing off for an activity removes its Firebase projection and shared media from Storage. Global **Share activities with buddies** remains the master on/off switch for the buddy network.

## Buddy Feed posts

On **Logbook → Buddies**, two or more friends who logged the same type within 10 minutes (not two different named sites) collapse into one section. The header stays visible, with the same accent rail as a trip on your log. Expand it to see each friend’s activity, then tap one to open it. Your own log does not create that section; you and one friend still show as that friend’s post. Every other shared activity looks like a social post. Tap the buddy’s **avatar or name** on a post (or on the shared activity details header) to open their friend profile.

- **Header** — your buddy’s avatar and name (tap either to open their profile). When other divers are tagged, a line under the name reads **with Alex**, or **with Alex and 2 others** (tap it to open the activity on **Map**, scrolled to **Buddies**). Recent posts show a short relative time (**5m**, **2h**, **3d**); older posts do not show a month and day in that corner.
- **Hero** — their featured photo or video when shared, and/or the dive depth profile (or snorkel map). Swipe when both are available.
- **Caption** — site, place, and key stats (notes stay on the full activity, not the feed post).
- **with** — the header line names who else was on the activity (**with Alex**, or **with Alex and 2 others**). Tap it to open that activity on **Map** and scroll to the **Buddies** section, where tagged divers show as avatars. When you are tagged, your avatar matches **Profile**. Linked friends use their GoDive profile photos, cached on-device.
- **👌 like** — at the bottom of the post, below a divider. The OK emoji tints blue when you like; the tally updates right away and is saved for everyone who can see the post. Your buddy gets a push: *"{Your name} liked your dive/snorkel."* Tap that notification (or the matching row in Home **Notifications**) to open the activity in their logbook. Tap again to unlike.
- **Comments** — next to the like control. Tap the comment bubble to open the shared activity, then the comment thread sheet (scrollable comments with a text field pinned at the bottom). When people have liked the activity, the thread starts with a line such as **Alex and 3 others liked this dive** (or **snorkel**). Tap **and 3 others** to list everyone who liked. Commenter avatars match Buddy Feed rules — your comments show your **Profile** photo; friends show their cached GoDive photos. Type **`@`** to mention a GoDive friend (autocomplete by name); in the thread, the full mentioned name shows in bold blue (without the `@`) for everyone who can see the comment. Your buddy gets a push: *"{Your name} commented on your dive/snorkel: {preview}"* (first ~50 characters of the comment). Anyone you `@mention` gets *"{Your name} mentioned you in a comment"* (with a short preview when present). Tap either notification (or the matching row in Home **Notifications**) to open the activity with the comment thread already open.

Tap the caption area to open the full shared activity. On the shared activity **Map** tab (expanded details), like and comment icons sit under the dive stats (comment count when there are comments), with **Add a comment…** under those controls. Shared notes, buddies, and **Marine Life** chips (the same species avatars as on your own map, when species were tagged) appear below the like/comment row. The tank tab does not repeat who shared the activity or that you were tagged. Tap the comment icon to open the thread; tap **Add a comment…** to open the same thread with the keyboard ready. Tap the like **number** to open that thread without the keyboard, including the likes line (**Alex and 3 others liked this dive**). Tap **and 3 others** there to show every liker. The OK hand still likes or unlikes.

On **your own** dive or snorkel (when sharing with friends is on), the same like and comment row appears on the **Map** tab so you can read and reply to buddy comments. You cannot like your own activity. Tap the like icon to open the comment thread and see who liked it — for example, **Alex and 3 others liked your dive** (or **snorkel**). Tap **and 3 others** to list everyone. The keyboard stays down so that line stays visible; tap **Add a comment…** when you want to type.

## Viewing friend photos and videos

**Buddy Feed** loads small thumbnails first so the list stays fast. Friend profile photos (and tagged / commenter avatars from the friend graph) are cached on-device so the same buddy’s avatar does not re-download for every post. Your own avatar on tags and comments uses your local **Profile** photo so it stays in sync with Profile. Featured **photos** in the feed stay at **thumbnail** fidelity while you scroll (no progressive crossfade to full quality in the list itself), so images may look a bit softer than the full-quality view you see when you open the activity. Featured **videos** **auto-play once** (muted) after you scroll them into view, streaming for playback rather than keeping a persistent copy on disk. Tap an activity to open the same map / tank / media layout you use on your own dives — photos crossfade from the thumbnail to full quality when available, and videos play from the shared clip (poster thumbnail first). Opening a friend activity refreshes shared media from Firestore and starts loading shared photos and videos in the background.

Tap a photo in the media grid or on the hero to open **fullscreen** — same playback as local buddy tagged media: edge-to-edge stills and videos, horizontal swipe between items, swipe down (or **X**) to close, tap to show/hide chrome, a center play/pause on videos, and pinch-zoom that stays when you let go (including while a video plays). Drag to look around the zoomed image, and pinch back out to swipe between items or close.

When you are tagged on that activity and you also logged the same outing, the media tab shows **Add to your activity** under the tab menu. It is grey until you tap it, then it turns blue and that photo or video is on your own recording. Tap again to take it off. Their original stays on their activity. A matched outing without a tag does not show the button.

Buddy media downloads use **Wi‑Fi or cellular**. Use **Settings → Activity Sharing → Upload media on wifi only** if you want your own full-quality **uploads** to wait for Wi‑Fi.

### Storage and offline access

GoDive keeps friends' media **lightweight** on your phone:

- **Videos stream** — friends' video clips play directly from the network and are never saved to disk.
- **Full-size photos are temporary** — when you open a shared activity, GoDive downloads full-quality photos for viewing, but these are kept only while the app is open. When you leave the app (background or quit), full-size content is automatically purged to save space.
- **Thumbnails persist** — small feed thumbnails stay in a compact on-device cache (up to about **80 MB** total for all friend media) so the Buddy Feed loads quickly on return.

Because full-quality photos and videos are not kept long-term, **friends' media is not available offline** after you leave the app. Thumbnails remain visible, and tapping a post will re-download full-quality content when you are back online.

Your own full logbook on your devices (and private iCloud sync) is unchanged — friends see a read-only shared copy, not co-edit rights. When you edit a shared dive (details, tags, buddies, media, and so on), GoDive updates that shared copy so friends see the latest info.

## Background uploads

Buddy-share uploads continue while GoDive is in the background for a limited time. Full-size media uploads one shared activity at a time, then starts the next. While one is uploading, GoDive shows progress on the Lock Screen and Dynamic Island — that count is for the current activity, not the whole log — unless **Settings → Activity Sharing → Show upload Live Activity** is off. A full-size upload stops on its own only after the network has been down and no new bytes have arrived for 3 minutes. A slow transfer that is still connected keeps going. An upload that was interrupted continues the next time you open GoDive. Finished photos and videos stay finished. If **Upload media on wifi only** is on, the full clips wait until Wi‑Fi returns, then continue on their own. **Retry** is for a clip that failed on its own.

## @mentions in notes

When editing **notes** on a dive or snorkel, type **`@`** to mention a GoDive friend (same autocomplete as comments). On the notes card, the full mentioned name shows in bold blue (without the `@`) for you and for buddies who can see the notes. Saving notes **tags them on that activity** if they are not already tagged. When you later **publish/share** the activity, they get the usual *tagged you* notification — there is no separate “mentioned in notes” push, and editing notes after the activity is already shared only updates tags (no new push).

## Tag friends on dives

When you connect with someone (or they connect with you), GoDive links them to your **Dive Buddies** roster. If you already had a buddy with a matching name, that roster row becomes the friend link instead of creating a duplicate — your existing dive and trip tags stay on the same person. The same name check runs when you **import a dive**, **tag a buddy on a dive or photo**, or **add a buddy** to your roster.

Linked friends show the GoDive pin on the lower-right of their avatar (Buddies list, friend profile, Home, activities, trips, and search). Tap them from a dive, trip, search, or **Profile → Buddies** to open their **friend profile** (not the local-only buddy detail page). Buddies who are not friends yet show an **Invite** button on the Buddies list and a blue **+** on the lower-right of their avatar on buddy detail — it creates your invite link and opens Messages (prefilled to their linked contact when you connected them in Contacts; otherwise the recipient field stays empty).

Tag friends on a dive from the dive overview **Buddies** sheet like any other buddy. Linked friends show their GoDive profile photo on the overview **Buddies** row (and on friend-shared activity **Buddies**) even when you have not saved a local Contacts photo for them. If they tagged you on a dive they shared, you appear in the **Buddies** row on that activity. When you also logged that outing, you can add their photos and videos to your recording from the media tab. The map and tank tabs do not add a separate “you were tagged” line.

When that roster includes a GoDive friend, the same sheet offers **Share with a buddy who did not record this dive?** (or **snorkel**). Pick that friend, then choose whether to share notes and whether to share photos and videos (both start off). Photos and videos included here show on the copy they accept. Air and heart rate are never included. They are tagged on your activity: **invited** shows under their name until they accept, then **shared**. They get a push. Tapping it opens your activity with **Accept** and **Decline** at the top of the map sheet. Accept opens the copy in their log. Decline leaves them on your activity. The invite also shows in Home **Notifications** and on **Logbook → Me**. After they accept, a copy is in their log with **Shared from {your name}** above the title. It counts in their totals and marine life. Later edits on either copy stay separate. If they already logged a matching activity, GoDive does not add a second one.

## Remove a friend

Swipe a friend in **Buddies** and choose **Unfriend**, or use the confirmation alert. They will no longer see your newly shared dives (and you won’t see theirs).

## Friend profile

Tap a friend’s name in **Buddies** (or their avatar or name on a **Buddy Feed** post) to open their **GoDive friend profile** (different from a local-only buddy page). The layout matches your own Profile page: featured header media, avatar, name, and a count of dives they’ve shared with you.

The blue sheet has three pages:

1. **Diver stats** — deepest, longest, top site, and top species from everything they’ve shared with you. Species names match the Field Guide (not internal catalog IDs).
2. **Activities** — logbook-style rows for their shared dives and snorkels. The page title stays pinned; use the **All** / **Together** control (top right) to show everything they’ve shared, or only activities you did together (tagged on their share, or linked in your log). Tap a row to open that shared activity.
3. **Shared media** — photos and videos from those shared activities. Tap to browse full screen like local buddy tagged media (swipe between items, swipe down to close, center play/pause on video, pinch to zoom, which stays until you pinch back out). An activity chip and buddy/fish buttons show tags view-only — no tagging or featured-star controls.

When they have both featured header media and dive sites with a location, the same **media / map** toggle as other buddy pages appears on the hero. Media is their GoDive account featured media (or a recent shared photo/video if they have not set a profile header yet). The map uses **blue** pins for sites from their shared activities and **red** pins for places you dived together; if a site has both, it shows **red**.

Local buddies who are **not** GoDive friends still use the buddy detail pages: **Dives together**, **Trips together**, and **Tagged media**.

Your **featured profile media** (the tagged photo or looping video in your Profile header) is uploaded to Firebase so friends can see it on your friend profile. It updates when your header media changes.
