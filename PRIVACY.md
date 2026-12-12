# Privacy

This policy describes the source code in this repository. Location handling was updated on 2026-12-12.

## Data on your Mac

Duskey saves brightness settings, daily schedules, timeout durations, setup completion, selected
location source, last successful location update time, and optional region coordinates in macOS UserDefaults under the app's bundle identifier
(`Andreupeak.Duskey` for the upstream app). There is no account or Duskey-operated server.

Coordinates from every source are validated and rounded to one decimal place before storage.
One tenth of a degree of latitude is about 11 km; longitude resolution varies with latitude.
Older stored coordinates are rounded when loaded. Region coordinates can still reveal where you live
or work. UserDefaults is unencrypted and may be readable by software running as your user or included
in system backups. Duskey does not claim to securely erase existing backups.

Open **Periodic → Sun Cycle**, expand location details, and select **Forget Saved Location** to
cancel pending lookups and remove the saved coordinates and update time. This also switches the source to Manual.
It does not revoke Apple's location permission; use **System Settings → Privacy & Security → Location Services**.
Time Slots and System Control work without a saved location.

To remove all preferences, quit Duskey first, then run `defaults delete Andreupeak.Duskey`.
This resets schedules, brightness settings, and setup as well as location. Forks using a different
bundle identifier must use their own identifier. Deleting the app alone does not remove UserDefaults.

On its first normal launch, Duskey copies known settings from the previous app's
`Andreupeak.Lumina` preferences domain into `Andreupeak.Duskey`. This happens locally,
once, without replacing existing Duskey settings. Imported coordinates are rounded to
0.1°. UI test builds do not read the previous app's preferences. The old domain is
retained for rollback and is never imported again, including after Forget Saved Location.
To remove that separate older copy as well, quit the previous app and run
`defaults delete Andreupeak.Lumina`. macOS may ask for location permission again because
Duskey has a new bundle identifier; no permission is transferred or bypassed.

## Location sources

| Source | Trigger | Network and retention |
| --- | --- | --- |
| Manual | You save valid latitude and longitude | Duskey makes no location network request; rounded coordinates stay on your Mac |
| Mac Location | You select it; on later launches only if selected and already authorized | Uses Apple's Core Location services, which may use Wi-Fi and Apple's network services; Duskey saves rounded coordinates and the update time |
| IP Estimate | You select it and confirm the disclosure | Sends an HTTPS request to `ipapi.co`; that provider sees your public IP and standard connection/request metadata, including a generic `Duskey` user agent; Duskey saves rounded coordinates |

The approximate country name is computed locally from the rounded coordinates using bundled
[public domain Natural Earth data](https://www.naturalearthdata.com/about/terms-of-use/).
Duskey does not contact a reverse geocoding service. It keeps only the latest saved region and
update time. A failed refresh leaves those values and the previous source in place.

IP Estimate is optional, may be inaccurate with VPNs or mobile networks, and is never an automatic
fallback or startup lookup. The provider's own [privacy policy](https://ipapi.co/privacy/) governs its
handling of the request. The provider states that it retains IP queries in logs for a limited time.
Duskey does not control that provider's logs or retention. It does not send
your saved coordinates, schedules, keyboard state, or a persistent identifier to the provider.

Requests use an ephemeral URLSession without a persistent cache, cookies, or credential storage.
Redirects are rejected. Responses must be successful HTTP responses, are limited to 16 KiB, and must
contain valid coordinates. Switching source or forgetting location cancels pending work; stale
callbacks cannot overwrite the new choice. Unneeded response fields such as city and IP are not saved.

## Keyboard activity and hardware

Duskey reads a system idle-time counter to determine whether to dim the backlight.
It does not install event taps, read typed text, log input, or transmit activity data.
It loads CoreBrightness from a fixed system framework path, checks required selectors, and controls
the first supported keyboard reported by that framework. It does not require administrator access.

## Tracking and dependencies

Duskey has no analytics, ads, crash-upload SDK, third-party runtime package, or automatic update check.
The privacy manifest declares local UserDefaults access, no tracking, and coarse location for the
optional IP lookup's app functionality. That declaration is conservatively marked linked because
the provider receives a raw IP address, even though Duskey has no account or device identifier.
This follows Apple's [data disclosure guidance](https://developer.apple.com/app-store/app-privacy-details/)
for IP addresses used for location. Manual coordinates and Mac Location remain local to Duskey;
data collected separately by Apple is governed by Apple's policies. GitHub and Apple apply their own policies
when you visit this repository, download releases, or use operating-system services.

Do not put coordinates, IP addresses, system serial numbers, or screenshots containing personal data
in public bug reports. See [SECURITY.md](SECURITY.md) for security-reporting instructions.
