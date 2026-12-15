# Trips & buddies

Plan vacations, see who you dive with, and review shared history — all from **Profile** and linked screens.

To connect with other GoDive accounts (QR / invite link) and see their shared dives, see [Friends](friends.md).

## Trips

Open **Profile → menu (☰) → Trips** to see **Trip planner**.

The **Trips** title uses the same collapsible large-title header as Logbook — it compacts when you scroll the list and expands when you scroll back to the top.

### Trip sections

Trips group into:

- **Upcoming** — start date still in the future  
- **Active** — started but not ended  
- **Past** — ended  

Each trip card is the same width as the other list cards. It shows the name and dates, countries, up to three buddy avatars (then **+N others**), and your dive and snorkel count. When the trip has photos or videos — yours, or media buddies shared on a shared trip — a square frame shows one at a time. Videos play on a loop, and the frame moves to the next on its own, the same way the home carousel does. Swipe and the next one starts playing. A trip with no media leaves that off.

An **upcoming** trip also surfaces as a **Trip on the horizon** banner at the top of Logbook.

### Create a trip

Tap **+** to open the full-height blue form (no grabber). Use **Cancel** to discard or **Done** to save:

- **Trip name** (required)  
- **Countries** — optional; blue **+** beside the Countries title opens a searchable list with flag emojis (same mapping as place lines on the map). Tap to select one or more; **Done** saves the selection  
- **Dates** — tap the **Start** field to open its calendar; after you pick a start day, the **End** field appears and its calendar opens on that same month (change the end day anytime; it stays on or after start)  
- **Buddies** — optional; blue **+** beside the Buddies title opens the roster picker (**Cancel**, **+** for a new roster buddy, **Done**)  

Trips cannot share any calendar days — if your dates overlap an existing trip, the form shows an error and **Done** stays disabled until you adjust the range.

Upcoming trips get local reminders **1 month** before (*Almost there!*), **1 week** before (*Pack your bags!*), and the **day before** (*…is tomorrow!*). There is no day-of reminder. Tapping a reminder opens that trip’s detail page. Turn trip reminders on or off in **Settings → Notifications → Trip Reminders** (also gated by **All notifications**).

Add **planned dive sites** on the trip detail page after saving (and you can still add or change buddies there). Tap **+** on planned sites to open the full-height blue picker (no grabber): **Cancel** discards changes; **Done** saves the selection. **Add buddy** on trip detail opens the same blue roster picker.

### Share a trip with a GoDive buddy

When you add a roster buddy who is already a **GoDive friend** (pin on their avatar) to a trip, GoDive asks whether to **share this trip** with them. If you share:

- They get a **push** and a Home **Notifications** row  
- Opening it shows a copy of the trip in their planner as an **Invite**  
- They **Accept** to keep it or **Decline** to remove it (your trip is unchanged)  
- When they **Accept**, you get a **Trip buddy joined** push  
- On your trip’s buddies grid: **You** (yourself); GoDive friends show **Invited**, **Joined**, or an **Invite** button (if you skipped sharing earlier); local-only buddies have no status label  

You remain the owner of trip details. If you change the **name, dates, countries, or planned dive sites**, their copy stays updated. They cannot edit those shared details on their copy.

### Trip detail

Each trip opens a map-forward overview:

- **Hero map** with planned (blue) and completed (red) site pins when applicable. On a **planned** (not-yet-started) trip with saved dive sites that have locations, the header opens on the **map** by default. When a trip has selected **countries** but no site pins yet, and the trip is **upcoming** or has no linked activities, the hero shows a **country-framed map** (zoomed to the destination region, no pins) instead of treating the map as empty — so your destination is visible even before you add specific dive sites. If selected countries are geographically close, they share one frame; if they are too spread apart, only the first country is framed. Upcoming trips with a country focus also **open on the map by default**. VoiceOver reads the framed country names aloud (for example, "Trip map, Indonesia, Malaysia"). When site pins exist, the map shows pins as usual.
    - Country maps cover about **100 countries**. "United States" frames only the contiguous 48 states, so a Hawaii trip will show the mainland framing rather than the islands. Fiji's map covers only islands west of 180° longitude.  
- **Stats** — dive count, underwater time, deepest, longest (after the trip starts)  
- **Pager pages** depend on trip phase:

=== "Before the trip starts"

    - Planned dive sites  
    - Planned buddies (roster grid with **You** and **Add buddy** — blue sheet with **Cancel**, **+**, and **Done**; **Cancel** discards, **Done** saves)

=== "After the trip starts"

    - Stats tiles  
    - **Trip activities** — the title shows a blue total on the right (how many activities are in view). On a shared trip, **Me** (default) or **All** changes that total. A trip is shared when at least one GoDive buddy is on it. **Me** is your linked dives and snorkels in the trip dates. **All** adds activities those buddies shared to this trip, and each card shows that person’s GoDive avatar in the top left (a shared outing shows each person). Until someone has shared one, **All** says **No Activities added by Buddies yet.** The toggle uses the same book and people icons as the activity log. Buddy dives use the same card as **Me** (site, dive number, date, depth, and time). Buddy snorkels use the same snorkel row. A buddy’s photo or video stays on the right of their card. When you and friends logged the same type within 10 minutes at the same site (a missing site can join one named site), each person still has their own card. Tap a card to open that activity. **Leave group** drops you off that outing and keeps the activity in your log. A trip with no GoDive buddies lists only your activities.  
    - **Marine life** — the title shows a blue total on the right (how many unique species are in view). On a shared trip, **Me** (default, species you tagged) or **All** (yours plus species on the activities buddies shared to this trip) changes that total. Each All tile shows the avatar of who tagged it, in the top left. Until those activities include a species, **All** says **No Marine Life added by Buddies yet.**  
    - **Trip media** — the title shows a blue total on the right (how many photos and videos are in view). On a shared trip, **Me** (default) or **All** (yours plus photos and videos on the activities buddies shared) changes that total. Each All item shows that person’s avatar in the top left. Until those activities include media, **All** says **No Media added by Buddies yet.**  
    - **Buddies** with dive counts, after media  

**Edit** opens trip settings for the person who created the trip. They can change the name, countries, dates, and buddies — same blue sheet as **New trip** (**Cancel** / **Done**; **Delete trip** at the bottom). On a shared trip, that same page includes **Share my activities** (on until you turn it off). While it is on, buddies on the trip can see your dives, snorkels, and media from these dates, including ones you already logged. Turning it off and back on brings those back. Notes stay on your log. A buddy still on an older version of GoDive shows dives they already shared with friends for those dates. Someone who joined a shared trip, and did not create it, gets **Settings** instead of **Edit**, and only sees that toggle. A trip that was never shared does not show the toggle.

**Share** exports a share card image with map, buddies, and species highlights (separate from sharing a trip copy with a GoDive friend).

### Linking dives to trips

When a trip has **started**, dives whose dates fall inside the trip window can **auto-link** (each dive belongs to at most one trip). You can also link manually from trip detail. Linked dives appear under the trip header in Logbook.

## Dive buddies

Open **Profile → menu (☰) → Buddies** for your roster.

The **Buddies** title compacts on scroll and expands when you return to the top of the list.

Your local **dive buddy** roster and **GoDive friends** appear in one list. Friends show the GoDive pin on the lower-right of their avatar; everyone else can be invited with **Invite** (SMS with your link). The **QR** button in the top bar still opens the share sheet for QR / copy link.

### Roster

Each buddy shows a name, an avatar, and a **dives together** count. The avatar is their GoDive profile photo when they have one (saved on this device so it does not download again). If they are not a GoDive user, or they have no profile photo, it is a photo you added for them, then a photo from a matched contact, then their initials. Tap **+** to open the blue **New buddy** sheet (**Cancel** / **Done**; optional Contacts link).

### Buddy detail

Tap a buddy for:

- Hero **media** or **map** of shared dive sites (toggle when sites exist)  
- Stats panel with avatar and dives-together count  
- Pager: **Dives together**, **Trips together**, **Your tagged photos**  

On a buddy who is **not** already a GoDive friend, a blue **+** sits on the lower-right of their avatar (slightly overlapping the circle). Tap it to create a share link and open Messages — if that buddy is linked to a phone contact, the message goes to their number; otherwise the recipient field stays empty so you can pick who to send it to.

Tap a dive or photo to open dive detail or full-screen media. In full-screen media, pinch to zoom a photo or a playing video — the zoom stays when you let go. Drag to look around, and pinch back out to swipe or close. The Home-style dive chip (lower left) opens the dive; **buddy** and **fish** share one glass control (lower right) and turn blue when that media is tagged. Tap **⋯** (upper right) to edit the buddy — change name and photo, **Connect to Contact** / **Change contact**, or **Disconnect contact**.

### Tag buddies on a dive

On dive detail **Map** tab → **Buddies** → **+**:

- Pick from your roster (checkmark to tag or untag)  
- **Done** saves all changes at once  
- **+** creates a **New buddy** (blue sheet: **Cancel** / **Done**) with optional Contacts link  

Importing FIT or UDDF files can create buddy names from the file; GoDive may fuzzy-match Contacts when you’ve granted access.

### Delete a buddy

From buddy **⋯** → edit sheet, **Delete buddy** removes them from the roster and untags them on all dives (with confirmation).

!!! tip "Your name"
    GoDive won’t tag a buddy whose name closely matches your own profile name on import or manual add.

## Equipment (related)

**Profile → menu (☰) → Equipment locker** stores your gear. The locker list uses the same scroll-collapsing **Equipment Locker** title as Trips and Buddies. Tap **+** for the full-height blue **New equipment** sheet (**Cancel** / **Done**). On that sheet, and when you edit an item, **Lookup image** stays grey until you enter a manufacturer and model. It then suggests three web photos for that manufacturer, model, and gear type. The photo you pick is saved on the item, the same as one you add yourself. When **Recurring service** is on, you can choose local **service reminders** (1 month prior, 1 week prior, 1 day prior, and/or day of service — or **No notifications**). New gear follows **Settings → Notifications → Gear Servicing** (default **1 week** when that toggle is on, none when off; also gated by **All notifications**); each item can override. Reminder text looks like *Your [gear] needs service in 1 week* (or *today*); tapping opens that item. Items with **Auto-add on import** link to new dives automatically. **Computer** is a gear type. Importing a Garmin FIT dive matches or creates a Garmin computer from the watch name and links it on that dive. From dive detail **Tank** tab → **Equipment**, attach locker items to a specific dive.

## Certifications (related)

**Profile → menu (☰) → Certifications** stores training cards with photos, agency, number, and date. Tap **+** to open the full-height blue **New certification** sheet (**Cancel** / **Done**). When you add a **PADI card photo** (digital eCard front, physical front, or physical back) while creating or editing a certification, GoDive reads the card on your device and can suggest the agency, certification name, number, date, instructor, dive shop, and shop identification number — review and edit before saving. The certifications list uses the same collapsible large-title header; each row shows the card photo, name with a certification/specialty badge, agency and **#**cert number, and the date attained. Open a card to see the photo header (switch **Front** / **Back** when both sides are saved), certification details including how many of your logged dives fall on or after the date you earned it, and instructor/shop info on a second page. On Profile **Diver stats**, your cards also appear as tiles (name, agency, date, and a small card-front photo on the right) that open the same detail page.

## Tagged media (related)

Photos and videos where you tagged yourself appear in the **Profile** header (hero), same idea as a buddy’s tagged-media banner.
