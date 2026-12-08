# VPN Network Quality Monitor for macOS

**A native macOS menu bar app that answers two questions at a glance: *"Is my traffic actually going through my VPN?"* and *"Is my connection good enough right now?"***

The app (built as **NetQualityBar**) sits in the macOS menu bar as a single shield icon: the letter inside is the network quality grade, and the shield itself shows the VPN status (solid when verified, faded when not, with a badge when a leak check fails). Click it and a small dropdown shows the numeric 0–100 **Network Quality Score**, the five measurements behind it, which metric is holding the grade back, and the public IP your traffic is leaving from.

- **Native and lightweight:** Swift, AppKit and SwiftUI. No Electron, no third-party dependencies, no Dock icon.
- **Built for video calls over a VPN:** metric weights and thresholds come from what breaks real-time audio and video (packet loss and jitter), not from what makes a speed test look good (raw bandwidth).
- **VPN verification you can trust:** the app doesn't take the VPN client's word for "Connected". It checks the public IP the internet actually sees against the exit IPs you expect.
- **Leak check:** routes, DNS, IPv6, stray network links, Wi-Fi, Location Services and time zone are checked too, so your traffic or location can't get out another way while the exit IP looks right.
- **No grade flapping:** rolling windows, a weakest-link cap and hysteresis keep the grade steady and honest.
- **Tested scoring engine:** the scoring logic lives in its own module with a self-test suite that runs on every build.

---

## Table of contents

1. [Why I built this](#why-i-built-this)
2. [What it looks like](#what-it-looks-like)
3. [The Network Quality Score](#the-network-quality-score)
   - [Metrics and weights](#1-metrics-and-weights)
   - [How each metric is scored](#2-how-each-metric-is-scored)
   - [Score, letter grade and description](#3-score-letter-grade-and-description)
   - [The weakest-link cap](#4-the-weakest-link-cap)
   - [Worked examples](#5-worked-examples)
   - [Provisional and unavailable scores](#6-provisional-and-unavailable-scores)
   - [Hysteresis: keeping the grade steady](#7-hysteresis-keeping-the-grade-steady)
4. [How the measurements are taken](#how-the-measurements-are-taken)
5. [VPN verification](#vpn-verification)
   - [Leak check](#leak-check)
6. [Installation](#installation)
7. [Using the app](#using-the-app)
8. [Configuration](#configuration)
9. [Uninstalling](#uninstalling)
10. [Architecture](#architecture)
11. [Testing](#testing)
12. [Debugging aids](#debugging-aids)
13. [Privacy and network usage](#privacy-and-network-usage)
14. [Design decisions and trade-offs](#design-decisions-and-trade-offs)
15. [Limitations](#limitations)
16. [Further reading](#further-reading)

---

## Why I built this

I travel often to visit friends and family, and I use a VPN to stay secure on whatever network I end up on: a relative's home Wi-Fi, a hotel, a café, an airport lounge. I care a lot about being able to do the work that I need to do, so two things matter to me all day:

1. **Is the VPN actually working?** A VPN client showing "Connected" doesn't prove that my traffic is leaving through the tunnel. Configurations drift, tunnels drop quietly, and split tunnelling or a network change can send traffic out the local connection without any obvious sign.
2. **Is my connection good enough for a video call *through that tunnel*?** A VPN adds a hop, latency and another point where packets can be lost. A network that looks fine without the VPN can be poor with it. Before a call I wanted to know if it was likely to go smoothly, or if I should move closer to the router, switch networks or tether to my phone.

The tools I had answered neither question well:

- **Speed tests** focus on bandwidth, which is rarely what ruins a call. A connection with 300 Mbps download can still freeze and turn audio robotic if it is dropping packets or has high jitter. A speed test is also a one-off snapshot, not an ongoing view.
- **VPN clients** report their own connection state, not whether the internet actually sees my traffic arriving from the VPN's exit IP.
- **Checking manually** (opening "what is my IP" sites, running `ping` in Terminal) works, but nobody does it before every call.

So I built a small menu bar app that answers both questions continuously and at a glance. A shield tells me if my traffic is verified as leaving through the VPN, and the letter inside it, measured *through* the tunnel, tells me how a video call is likely to go. One look at the menu bar is enough.

---

## What it looks like

### Menu bar

<img src="docs/images/menu-bar-icons.png" alt="The menu bar icon in every state on light and dark menu bars. Rows: protected (solid shield with the grade letter inside), leak detected (the same with a round exclamation-mark badge on the top-right corner), not protected (faded shield outline, letter still solid), paused (faded shield outline with a pause symbol instead of the letter). Columns A, B, C, D, F and no grade (a dash)." width="100%">

*Every icon state at 2× on light and dark menu bars, rendered by the app's own `--icon-sheet` mode (see [Debugging aids](#debugging-aids)).*

The menu bar item is one monochrome shield, drawn as a template image so it fits in with the system's own icons in light mode, dark mode and on tinted menu bars.

| What you see | Meaning |
|---|---|
| **Letter inside the shield** | The network quality grade: `A`, `B`, `C`, `D` or `F`. Only the letter is shown; the +/− and the 0–100 score are in the dropdown. A dash (`–`) means the first measurements are still being collected. |
| **Solid outline** | **VPN verified:** your public IP matches one of your expected VPN exit IPs |
| **Round `!` badge** on the top-right corner | **VPN verified, leak detected:** your traffic leaves through the VPN, but at least one [leak check](#leak-check) failed. Which one is listed in the dropdown. |
| **Faded outline** | **Not via VPN** (public IP doesn't match), **VPN down**, or **VPN unverified** (no exit IPs configured, or the IP lookup failed or was inconclusive). This outranks the leak checks, so there's no badge. The letter stays solid, because the network grade is still measured. |
| **Pause symbol** (two bars) in a faded outline | **Checks paused** from the dropdown. Nothing is being measured, so no grade or VPN verdict is shown. |

While a public IP lookup is in progress (after a network change or wake), the icon keeps its last state; at launch the outline starts faded until the first lookup verifies the exit.

**Pausing checks.** Choose **Pause Checks** in the dropdown to stop everything for a while: pings, IP lookups, leak checks and speed tests (one already running finishes). The dropdown keeps the last results, marked as from before the pause. **Resume Checks** starts measuring afresh, as after a network change. Pausing isn't saved: the app always starts with checks running.

Hovering over the icon shows a tooltip with the VPN state and the exact grade and score, e.g. `VPN verified · Network quality A− (91/100)`.

### Dropdown

<img src="docs/images/dropdown.png" alt="Dropdown showing score 94 (A, Excellent), the five metrics with green dots, and VPN verified" width="270">

*Rendered by the app's own `--snapshot` mode (see [Debugging aids](#debugging-aids)). The public IP has been replaced with a documentation-range address.*

The full dropdown, including the menu items below the metrics:

```
┌──────────────────────────────────────────┐
│ 91  A−                         Excellent │  ← score, grade, description
│ Provisional · speed not measured yet     │  ← note (only when relevant)
├──────────────────────────────────────────┤
│ ● Latency                          62 ms │
│ ● Packet Loss                         0% │  ← coloured dot per metric
│ ● Jitter                          4.8 ms │
│ ● Upload Speed                 18.3 Mbps │
│ ● Download Speed                 94 Mbps │
│ ✓ VPN verified              203.0.113.7  │  ← VPN state + public IP
├──────────────────────────────────────────┤
│ Run Speed Test                           │
│ VPN Exit IPs…                            │
│ Trust Current IP as VPN Exit             │  ← only shown when IP isn't trusted
├──────────────────────────────────────────┤
│ Launch at Login                     On   │
│ Quit                                ⌘Q   │
└──────────────────────────────────────────┘
```

- Each metric has a **coloured dot**: green (metric score ≥ 80), yellow (70–79) or red (< 70). A grey dot means the metric hasn't been measured yet.
- The metric that **limits the grade** (see the [weakest-link cap](#4-the-weakest-link-cap)) is shown in **bold**, and the header says so, e.g. *"Jitter limits the grade"*.
- Hovering over a metric shows its individual 0–100 score and its weight.
- If a recent burst of packet loss is driving the loss score, the value shows the last-minute figure, e.g. `4.2% (1 min)`.
- While a scheduled speed test is waiting for a call to end, the header note says *"Speed test paused while microphone is in use"*.

---

## The Network Quality Score

The Network Quality Score is a single 0–100 number, shown as a letter grade, that estimates how suitable the connection is for **real-time video calls through a VPN**. It is meant for **situational awareness, not troubleshooting**: one glanceable grade that tells you when a call may suffer and when moving might help.

Calculating it takes four steps:

1. Turn each of the five raw measurements into a **metric score** from 0 to 100.
2. Combine them into a **weighted average** and round it half up to a whole number.
3. Apply the **weakest-link cap**, so one bad metric can't hide behind four good ones.
4. Smooth the displayed result with **hysteresis** so it doesn't jump around.

The full specification is in [`network-quality-scoring.md`](network-quality-scoring.md). The implementation is in [`Sources/NetQualityCore/Scoring.swift`](Sources/NetQualityCore/Scoring.swift).

### 1. Metrics and weights

| Metric | Weight | What it measures | Why it matters on a call |
|---|---:|---|---|
| **Packet loss** | **35%** | Share of probes that never got a reply | Frozen video, robotic or dropped audio. Real-time media isn't retransmitted, so a lost packet is lost for good. |
| **Latency** (RTT) | **25%** | Median round-trip time to a server beyond the VPN | Conversational delay, people talking over each other |
| **Jitter** | **25%** | How much the round-trip time varies from one probe to the next | Choppy audio. Call apps hide jitter with a buffer, but a bigger buffer adds delay. |
| **Upload throughput** | **10%** | Upload speed from a periodic speed test | Sending your camera video and screen share |
| **Download throughput** | **5%** | Download speed from a periodic speed test | Receiving other participants' video |
| | **100%** | | |

**Why these weights?** The three continuous metrics (loss, latency and jitter) carry **85%** of the score because they are what actually breaks calls. Bandwidth carries only 15% because a call needs only a few Mbps: a 1080p call sends about 3–4 Mbps and 720p about 1.5–2.5 Mbps. Above that, extra bandwidth does nothing for call quality. Upload is weighted more than download because what you *send* (camera and screen share) is usually the bottleneck on home and travel connections, which tend to be asymmetric.

**Formula:**

```text
weighted_score = packet_loss_score × 0.35
               + latency_score     × 0.25
               + jitter_score      × 0.25
               + upload_score      × 0.10
               + download_score    × 0.05
```

The result is rounded **half up** (93.5 → 94). The app uses integer arithmetic for this so that `.5` values round exactly and don't suffer from floating-point error.

### 2. How each metric is scored

Each raw measurement maps to a metric score using step thresholds, checked from best to worst; the first match wins. All boundaries are **inclusive** (50 ms scores 100, 50.1 ms scores 90).

#### Latency: median round-trip time over the last 60 seconds

Calls feel natural up to about 150 ms RTT and stay usable up to about 250 ms. 50–100 ms is normal through a VPN, so it is barely penalised.

| Median RTT | Score |
|---|---:|
| ≤ 50 ms | 100 |
| ≤ 100 ms | 90 |
| ≤ 150 ms | 75 |
| ≤ 200 ms | 55 |
| ≤ 300 ms | 30 |
| ≤ 400 ms | 10 |
| > 400 ms | 0 |

**Spike penalty (−10 points):** a good median can hide occasional large spikes, which cause freezes and people talking over each other. If the **95th-percentile RTT is more than 2× the median *and* at least 30 ms above it**, 10 points are subtracted from the latency score (minimum 0). This needs at least 20 replies in the window so that one slow reply can't trigger it.

#### Packet loss: two windows, the worse one counts

Packet loss is scored over **two windows**, and the **lower** of the two scores is used.

**Last 5 minutes:** steady, low-level loss. With a probe every 0.5 s this window holds about 600 probes, so one lost probe is about 0.17%.

| Loss (5 min) | Score |
|---|---:|
| 0% | 100 |
| > 0% to 0.1% | 90 |
| > 0.1% to 0.5% | 75 |
| > 0.5% to 1% | 50 |
| > 1% to 2% | 25 |
| > 2% to 3% | 10 |
| > 3% | 0 |

**Last 60 seconds:** bursts. A 10-second burst of 20% loss is only 0.67% when averaged over 5 minutes, but it ruins that part of the call. This window holds about 120 probes, so one lost probe is about 0.8%. The thresholds are looser so that a single lost probe doesn't sink the grade. At least 10 probes are needed.

| Loss (60 s) | Score |
|---|---:|
| ≤ 2% | 100 |
| ≤ 5% | 75 |
| ≤ 10% | 50 |
| > 10% | 10 |

#### Jitter: mean change between consecutive round-trip times over the last 60 seconds

Call apps absorb about 20–30 ms of jitter in their buffers without trouble. Beyond that, audio starts to break up or the buffer adds noticeable delay.

| Jitter | Score |
|---|---:|
| ≤ 10 ms | 100 |
| ≤ 20 ms | 90 |
| ≤ 30 ms | 75 |
| ≤ 50 ms | 50 |
| ≤ 75 ms | 25 |
| > 75 ms | 0 |

#### Upload throughput

A 1080p call sends about 3–4 Mbps and 720p about 1.5–2.5 Mbps. Anything above about 5 Mbps doesn't improve a call.

| Upload | Score |
|---|---:|
| ≥ 5 Mbps | 100 |
| ≥ 3 Mbps | 90 |
| ≥ 2 Mbps | 75 |
| ≥ 1.5 Mbps | 50 |
| ≥ 1 Mbps | 25 |
| < 1 Mbps | 0 |

#### Download throughput

Gallery view with several HD streams uses a few Mbps.

| Download | Score |
|---|---:|
| ≥ 10 Mbps | 100 |
| ≥ 5 Mbps | 90 |
| ≥ 3 Mbps | 75 |
| ≥ 2 Mbps | 50 |
| ≥ 1 Mbps | 25 |
| < 1 Mbps | 0 |

### 3. Score, letter grade and description

The final score maps to a letter grade (its letter inside the menu bar shield, the full grade in the dropdown) and a plain-English description (shown in the dropdown). The colour band is the same one used for the per-metric dots.

| Numeric score | Letter grade | Description | Colour band | What to expect on a video call |
|---|:---:|---|:---:|---|
| 97–100 | **A+** | Excellent | 🟢 Green | Flawless. Nothing to worry about. |
| 93–96 | **A** | Excellent | 🟢 Green | Flawless in practice. |
| 90–92 | **A−** | Excellent | 🟢 Green | Smooth; at most minor, unnoticeable imperfections. |
| 87–89 | **B+** | Very good | 🟢 Green | Smooth for nearly all calls. |
| 83–86 | **B** | Good | 🟢 Green | Reliable; the occasional brief hiccup is possible. |
| 80–82 | **B−** | Good | 🟢 Green | Fine for calls, with some headroom used up. |
| 77–79 | **C+** | Acceptable | 🟡 Yellow | Usable, with noticeable glitches from time to time. |
| 73–76 | **C** | Acceptable | 🟡 Yellow | Usable, but expect occasional freezes or choppy audio. |
| 70–72 | **C−** | Marginal | 🟡 Yellow | Borderline. Consider turning off video or moving. |
| 67–69 | **D+** | Poor | 🔴 Red | Frequent problems likely. |
| 63–66 | **D** | Poor | 🔴 Red | Calls will be visibly and audibly degraded. |
| 60–62 | **D−** | Poor | 🔴 Red | Barely workable. |
| 0–59 | **F** | Unacceptable | 🔴 Red | Not suitable for a call. Change networks if you can. |

> The dropdown uses the typographic minus sign (`−`, U+2212) in grades like `A−`, so they line up properly with `A+`.

### 4. The weakest-link cap

**A call is only as good as its worst metric.** Perfect latency doesn't make up for choppy audio. A plain weighted average lets one bad metric hide: 40 ms of jitter with everything else perfect averages to **88 (B+, "Very good")**, but in practice the call has noticeably choppy audio.

So after the weighted score is calculated, the **lowest individual metric score limits the overall score**:

| Worst metric score | Maximum overall score | Highest possible grade |
|---|---:|---|
| 90–100 | no limit | A+ |
| 75 | 89 | B+ (Very good) |
| 50–55 | 79 | C+ (Acceptable) |
| 25–30 | 72 | C− (Marginal) |
| 10 | 66 | D (Poor) |
| 0 | 59 | F (Unacceptable) |

This also handles the extreme cases: packet loss above 3%, RTT above 400 ms, jitter above 75 ms or upload below 1 Mbps each give that metric a score of 0, which caps the grade at **F**.

When the cap applies, the dropdown names the limiting metric (e.g. *"Packet Loss limits the grade"*) and shows it in bold. If two metrics tie for worst, the more heavily weighted one is named.

### 5. Worked examples

**A good VPN connection**

| Metric | Measurement | Metric score | × Weight | Contribution |
|---|---:|---:|---:|---:|
| Latency | 70 ms | 90 | 0.25 | 22.5 |
| Packet loss | 0% | 100 | 0.35 | 35.0 |
| Jitter | 8 ms | 100 | 0.25 | 25.0 |
| Upload | 10 Mbps | 100 | 0.10 | 10.0 |
| Download | 50 Mbps | 100 | 0.05 | 5.0 |
| | | | **Total** | **97.5** |

97.5 rounds to **98**. The worst metric score is 90, so no cap applies. Result: **98/100, A+, Excellent.** The 70 ms of latency that comes with a VPN costs only a couple of points.

**Mixed conditions**

| Metric | Measurement | Metric score | Contribution |
|---|---:|---:|---:|
| Latency | 120 ms | 75 | 18.75 |
| Packet loss | 0.3% | 75 | 26.25 |
| Jitter | 15 ms | 90 | 22.5 |
| Upload | 4 Mbps | 90 | 9.0 |
| Download | 20 Mbps | 100 | 5.0 |
| | | **Total** | **81.5** |

81.5 rounds to **82**. The worst metric score is 75, which caps at 89, so no change. Result: **82/100, B−, Good.**

**One bad metric (the weakest-link cap in action)**

| Metric | Measurement | Metric score | Contribution |
|---|---:|---:|---:|
| Latency | 20 ms | 100 | 25.0 |
| Packet loss | 0% | 100 | 35.0 |
| Jitter | 40 ms | **50** | 12.5 |
| Upload | 50 Mbps | 100 | 10.0 |
| Download | 200 Mbps | 100 | 5.0 |
| | | **Total** | **87.5** |

The weighted average is **88 (B+)**, but jitter scores 50, which caps the overall score at **79**. Result: **79/100, C+, Acceptable**, with *"Jitter limits the grade"* shown in the dropdown. That matches the choppy audio you would actually hear.

### 6. Provisional and unavailable scores

**A missing measurement counts as unknown, not as zero.** The app never penalises a metric it hasn't been able to measure yet.

- **Provisional:** the speed test runs about 20 seconds after launch, so for the first moments only latency, loss and jitter are known. The score is then computed from the weights that *are* known (re-normalised over 85% instead of 100%), and the dropdown says *"Provisional · speed not measured yet"*.
- **Unavailable:** if latency, packet loss or jitter isn't available yet (fewer than 10 probes collected), no score is shown. The dropdown says *"Measuring…"* (or *"Offline"* when there is no network) and the menu bar shield shows `–` instead of a letter.
- **Total failure:** if 50% or more of probes are lost and latency or jitter can't be measured, the score is **0 (F)** with the note *"No replies from the measurement target"*. A dead connection is a real result, not missing data.

### 7. Hysteresis: keeping the grade steady

A grade that flips every few seconds is noise, not information. The raw score is recalculated **every 5 seconds**, but the *displayed* score changes only when the change persists:

- **It goes down** only after **every** raw score for **15 seconds** has been lower than the displayed one. It then drops to the *best* of those recent scores, so a single bad sample doesn't decide how far it falls.
- **It goes up** only after **every** raw score for **30 seconds** has been higher. It then rises to the *worst* of those recent scores.

The asymmetry is deliberate. It is more useful to warn quickly about a degraded connection than to celebrate a recovery that might not last. Hysteresis is reset on a network change, since old history doesn't apply to a new network.

---

## How the measurements are taken

| What | How | Cadence and window |
|---|---|---|
| **Latency** | `/sbin/ping` to `1.1.1.1` (by default), sent *through* the VPN. Median RTT of successful replies, plus the 95th percentile for the spike penalty. | 2 probes per second; last 60 s |
| **Jitter** | Mean absolute difference between consecutive RTTs (RFC 3550-style inter-arrival variation, without the exponential smoothing) | Last 60 s |
| **Packet loss** | Lost probes ÷ sent probes. A probe counts as lost after 2 s with no reply. A late reply that arrives after that is still recorded, so it isn't counted as lost. | Last 5 min (≈600 probes) **and** last 60 s (≈120 probes); the worse score counts |
| **Upload / download** | Apple's built-in `/usr/bin/networkQuality -c -s -M 20`: JSON output, download and upload tested one after the other, at most 20 s | 20 s after launch, then every 30 min, 30 s after a network change, or on demand. Retried after 5 min if it fails. Scheduled tests wait while you're on a call (see below). |
| **VPN status** | Public IP from `api.ipify.org` and `checkip.amazonaws.com` (they must agree; `icanhazip.com` is the fallback), compared with your expected exit IPs or CIDR ranges | Every 60 s, and 3 s after a network change or wake from sleep |

A few details that keep the measurements honest:

- **Measure through the tunnel, to a destination beyond it.** Pinging the VPN gateway would only measure the first hop. Pinging a stable public server beyond the VPN reflects the path your call traffic actually takes.
- **Speed tests don't pollute the other metrics.** A speed test saturates the link on purpose, which inflates latency and jitter and can cause loss. Probes sent during a speed test, plus 3 seconds afterwards while queues drain, are left out of latency, jitter and loss. The dropdown says *"Speed test running · its pings aren't scored"* while one runs.
- **Speed tests never interrupt a call.** A speed test fills your connection for up to 20 seconds, which would freeze video and break up audio mid-meeting. So when a scheduled test is due, the app first checks whether any app is using a microphone (Zoom, Teams, Meet in a browser, FaceTime and so on). If one is, or was within the last 2 minutes, the test waits; the app checks again every 10 s and runs the test once the microphone has been idle for 2 minutes. The 2-minute gap also covers short breaks between back-to-back calls. The app only reads whether an audio input device is running; it never opens or listens to the microphone, so no microphone permission is needed. **Run Speed Test** in the menu always runs immediately.
- **Network changes start from a clean slate.** When the network path changes (switching Wi-Fi, the VPN coming up or going down) or the Mac wakes from sleep, old measurements no longer apply. The probe history, hysteresis and throughput results are cleared, the VPN is re-checked and a new speed test is scheduled.
- **No root privileges needed.** macOS `ping` allows intervals of 0.1 s and above without `sudo`, and `networkQuality` ships with macOS 12 and later.
- **Self-healing probe process.** If `ping` exits (for example when the network drops), it is restarted after 3 seconds.

---

## VPN verification

The VPN shows as **verified** only when the **public IP the internet sees** matches an entry in your list of expected VPN exit IPs. The VPN client reporting "Connected" is deliberately *not* treated as proof.

How it works:

1. The app asks two independent IP lookup services for your public IP. Both answers must agree. If one fails, a third service is used. If they disagree, the result is *unverified* rather than guessed.
2. The IP is compared with your list of **expected exit IPs**. Entries can be:
   - single IPv4 addresses: `203.0.113.7`
   - IPv4 CIDR ranges: `198.51.100.0/24`
   - IPv6 addresses or ranges: `2001:db8::/32`
3. The result is one of:

| State | Icon | Shown as | When |
|---|---|---|---|
| Protected | `checkmark.shield` | **VPN verified** | Public IP matches an expected exit |
| Unprotected | `shield.slash` | **Not via VPN** | Public IP doesn't match any expected exit |
| Unknown | `shield.slash` | **VPN unverified** | No exit IPs configured, the lookup failed or the services disagreed |
| Checking | `shield` | **Checking VPN…** | Lookup in progress |

**Setting up your exit IPs.** Most commercial VPN providers rotate through a pool of exit IPs, so a CIDR range for your provider's servers (or the servers you usually use) often works better than single addresses. There are two ways to add them:

- **Trust Current IP as VPN Exit:** connect to your VPN, open the dropdown and choose this item. You will be asked to confirm, and the current public IP is added to the list. The item only appears when the current IP isn't already trusted.
- **VPN Exit IPs…:** edit the full list. Separate entries with commas, spaces, semicolons or new lines. Invalid entries are rejected with a message naming them.

With nothing configured, the menu bar shield's outline stays faded, because the app can't verify what it hasn't been told to expect.

### Leak check

A verified exit IP proves that *some* traffic leaves through the VPN. It doesn't prove that *all* of it does. The leak check looks for the other ways your traffic, or your physical location, can get out. Each check is a row in the **Leak check** section of the dropdown, with a coloured dot:

- **Green:** passed.
- **Red:** failed. The menu bar shield gets a `!` badge, and you get a notification the first time it fails.
- **Grey:** unconfirmed. The check couldn't decide, for example because a lookup failed or a setting isn't filled in yet. Grey never changes the menu bar icon.

Hover over a row to see why it passed or failed.

#### Summary

| Check | Question it answers | How often it runs | Network use |
|---|---|---|---|
| *VPN row* (above the leak check) | Does IPv4 traffic leave from one of my exit IPs? | Every 60 s, and after a network change or wake | 2 small HTTPS requests |
| [Traffic route](#traffic-route) | Is every IPv4 and IPv6 route on this Mac pointed into the tunnel? | Every 10 s, when you open the menu, and after a network change or wake | None |
| [DNS servers](#dns-servers) | Are the Mac's DNS servers reached through the tunnel? | Every 10 s, when you open the menu, and after a network change or wake | None |
| [IPv6](#ipv6) | Does IPv6 traffic leave from one of my exit IPs? | Every 60 s, and after a network change or wake | Up to 2 small HTTPS requests |
| [DNS resolver](#dns-resolver) | Where do my DNS lookups come out on the internet? | Every 60 s, and after a network change or wake | 1 DNS query |
| [Network links](#network-links) | Is the Mac connected only by wire? | Every 10 s, when you open the menu, and after a network change or wake | None |
| [Wi-Fi](#wi-fi) | Is the Wi-Fi radio off? | Every 10 s, when you open the menu, and after a network change or wake | None |
| [Location Services](#location-services) | Can apps read my physical location? | Every 60 s, and after a network change or wake | None |
| [Time zone](#time-zone) | Does the clock give away where I am? | At launch, hourly, and when you change the expected time zone | None |

The first four answer *"does all my traffic go through the tunnel and out my exit IP?"*. The rest cover ways your location can get out even when the tunnel is perfect.

**Two setups.** The checks fit two ways of running the VPN:

- **VPN on the router** (the Mac wired to a router that tunnels everything). The Mac can't see past the router, so Traffic route and DNS servers show grey. The exit IP, IPv6 and DNS resolver checks still prove the traffic comes out where it should.
- **VPN on the Mac** (for example the WireGuard app on a laptop over Wi-Fi). Every check applies. Network links and Wi-Fi will be red, because the Mac is on Wi-Fi. That's expected when you are knowingly working this way, for example from a café while travelling, or as a fallback when the router setup isn't available.

#### Traffic route

**What it catches:** a VPN that's connected but doesn't carry everything. Examples are split tunnelling, IPv6 left out of the tunnel, or a WireGuard `AllowedIPs` that covers only part of the internet.

**How:** the app asks the kernel which network interface it would use to reach several internet addresses: `1.1.1.1`, `8.8.8.8` and `208.67.222.222` for IPv4, and `2606:4700:4700::1111` and `2001:4860:4860::8888` for IPv6. It does this by connecting a UDP socket, which picks a route but sends nothing. The addresses sit in different halves of the address space, because full-tunnel clients usually install two half-routes (`0.0.0.0/1` and `128.0.0.0/1`) and a broken config can cover only one of them.

- **Passes:** every address routes into a tunnel interface (`utun`, `ipsec`, `ppp`). The row shows the interface, for example `utun8`.
- **Fails:** a tunnel is up, but some traffic routes around it. The row shows which, for example `IPv6 → en0`.
- **Grey:** there's no tunnel on the Mac (VPN on the router, or the VPN is down), or there's no route to the internet at all.

macOS keeps several `utun` interfaces for its own services. They only have link-local addresses, so they're not mistaken for a VPN.

#### DNS servers

**What it catches:** DNS queries sent to the local network, typically the café or hotel router, instead of through the tunnel. Even when your traffic is tunnelled, the local network then sees every site you look up.

**How:** the app reads the system's default DNS servers (`State:/Network/Global/DNS` in the System Configuration store) and checks which interface each one is reached over, the same way as Traffic route.

- **Passes:** every server is reached through the tunnel, for example `10.66.0.1`.
- **Fails:** a server is reached outside the tunnel, for example `192.168.8.1 via en0`. Set the DNS server in the VPN config (`DNS =` in WireGuard).
- **Grey:** no tunnel on the Mac, or DNS goes only to a local proxy (`127.0.0.1`). In that case, the DNS resolver check shows where the proxy forwards to.

This check looks at where queries are *sent*. The DNS resolver check below looks at where they *come out*. Together they catch a leak at either end.

#### IPv6

**What it catches:** IPv6 traffic that reaches the internet directly. This is the most common VPN leak: the tunnel carries IPv4, but the local network also hands out IPv6, and apps prefer it.

**How:** requests to IPv6-only lookup services (`api6.ipify.org`, falling back to `ipv6.icanhazip.com`). These hosts have no IPv4 address, so any answer proves IPv6 reaches the internet, and tells you from which address.

- **Passes:** the IPv6 address is one of your expected exit IPs, or there's no IPv6 connectivity at all.
- **Fails:** IPv6 reaches the internet from an address that isn't one of your exits.
- **Grey:** the Mac has a global IPv6 address, but both lookups failed.

#### DNS resolver

**What it catches:** DNS lookups that come out on the internet somewhere other than your VPN, typically at the local ISP's resolver.

**How:** the app looks up `whoami.akamai.net` through the system resolver, the same way every app does. Akamai's servers answer with the public IP of the resolver that asked them, which is where your lookups really come out.

- **Passes:** that resolver is one of your VPN exit IPs or a [trusted resolver](#setting-it-up).
- **Fails:** it's somewhere else.
- **Grey:** the lookup failed, or no exit IPs are set yet.

#### Network links

**What it catches:** a second way out. With the VPN on the router, any Wi-Fi or cellular link lets traffic leave without going through the router's tunnel.

**How:** the interfaces `NWPathMonitor` reports as usable.

- **Passes:** only wired Ethernet links are active.
- **Fails:** Wi-Fi or cellular is active, or the primary link isn't wired. This is expected when you run the VPN on the Mac over Wi-Fi.

#### Wi-Fi

**What it catches:** a Wi-Fi radio that's on. Even unconnected, it can join a known network on its own, and nearby access points it scans can reveal your location.

**How:** CoreWLAN reports whether the radio is powered on.

- **Passes:** the radio is off, or the Mac has no Wi-Fi hardware.
- **Fails:** the radio is on. This is expected when you run the VPN on the Mac over Wi-Fi.

#### Location Services

**What it catches:** apps and websites you've allowed reading your physical location directly, whatever your IP says.

**How:** `CLLocationManager.locationServicesEnabled()`.

- **Passes:** Location Services are off.
- **Fails:** they're on.

#### Time zone

**What it catches:** a clock that gives away where you are. Websites can read your time zone, and a time zone that doesn't match your exit IP's location stands out.

**How:** reads the system time zone (shown in the row) and the "Set time zone automatically" setting.

- **Passes:** the time zone is set by hand and matches your expected time zone.
- **Fails:** automatic time zone is on (it follows your physical location), or the time zone doesn't match.
- **Grey:** no expected time zone is set.

It runs hourly rather than every minute because it only changes when you travel.

#### Cost

The checks are cheap. The four local checks (Traffic route, DNS servers, Network links, Wi-Fi) are a handful of system calls every 10 seconds and send no traffic. The network checks add a few small HTTPS requests and one DNS query a minute, a few kilobytes in all; see [Privacy and network usage](#privacy-and-network-usage). Nearly all of the app's network use is the speed test, not the leak check.

#### Notifications

When a check newly fails, or the exit IP changes to one you haven't listed, the app posts a macOS notification. It asks for permission the first time. A check that stays failed doesn't notify again.

#### Setting it up

Choose **Leak Check Settings…** in the menu:

- **Trusted DNS resolvers:** if DNS goes through the tunnel to a public resolver (for example Cloudflare) instead of one on the VPN server, that resolver's IP won't be your exit IP. List it here (CIDR ranges are allowed). If DNS is answered on the VPN server itself, your exit IP is enough and this can stay empty.
- **Expected time zone:** the VPN exit's time zone, for example `America/New_York`. Set the Mac's time zone to the same value by hand in System Settings → General → Date & Time, with "Set time zone automatically" off.

#### What it can't check: the kill switch

The leak check can't test what happens when the tunnel drops, because that means taking the tunnel down. Test it by hand after any change to the VPN setup: stop WireGuard on the server (or block its port) and confirm the Mac loses internet access instead of falling back to the local connection. With the VPN on the router, that's the router's kill switch. With the WireGuard app on the Mac, it's the tunnel's "Block untunneled traffic (kill-switch)" option. If the kill switch works, a dropped tunnel shows in the app as offline, never as *Not via VPN* with a local IP.

---

## Installation

The app is built from source with Apple's free command-line developer tools. You don't need the full Xcode app.

### Requirements

| Requirement | Details |
|---|---|
| macOS | **13 Ventura or later** (tested on macOS 26 on Apple Silicon) |
| Xcode Command Line Tools | Provides Swift 5.9+ and `codesign` |
| Mac architecture | Builds for your Mac's own architecture (Apple Silicon or Intel) |

### Step 1: Install the Xcode Command Line Tools

If you haven't already installed them (check with `swift --version`):

```bash
xcode-select --install
```

Follow the dialog that appears. Once it finishes, confirm that Swift 5.9 or newer is available:

```bash
swift --version
```

### Step 2: Get the code

```bash
git clone https://github.com/<your-username>/network_quality_mac_app.git
```

```bash
cd network_quality_mac_app
```

### Step 3: Build and install

To build the app, install it in `/Applications` and launch it in one step:

```bash
./build.sh --install
```

This script:

1. **Runs the scoring self-tests** (`swift run -c release SelfTest`). If any test fails, the build stops.
2. **Builds a release binary** (`swift build -c release --product NetQualityBar`).
3. **Assembles the app bundle** at `build/NetQualityBar.app` with [`Resources/Info.plist`](Resources/Info.plist). The plist sets `LSUIElement`, which makes it a menu bar-only app with no Dock icon.
4. **Ad-hoc code-signs** the bundle (`codesign --sign -`), which is enough to run it on your own Mac.
5. With `--install`: quits any running copy, replaces `/Applications/NetQualityBar.app` and launches it.

To only build, without installing:

```bash
./build.sh
```

The app is then at `build/NetQualityBar.app`. Open it from Finder or with `open build/NetQualityBar.app`.

### Step 4: First-run setup

1. Look for the **shield** in the menu bar. It shows `–` inside for the first few seconds while probes are collected, then a provisional grade appears. A full grade follows once the first speed test finishes, about 20–40 seconds after launch.
2. **Connect to your VPN**, open the dropdown and choose **Trust Current IP as VPN Exit**, or enter your provider's ranges with **VPN Exit IPs…**. The shield's outline turns solid once the public IP matches.
3. Optional: choose **Launch at Login** so the app starts automatically. It uses macOS's `SMAppService`, so it appears in *System Settings → General → Login Items*.

### A note on Gatekeeper

Because you build the app yourself on your own Mac, macOS doesn't quarantine it and it opens normally. If you copy a pre-built `NetQualityBar.app` to *another* Mac, Gatekeeper will block it because it is only ad-hoc signed, not notarised. In that case, right-click the app, choose **Open** and confirm, or simply build it from source on that Mac.

---

## Using the app

| Menu item | What it does |
|---|---|
| **Run Speed Test** | Runs a throughput test now, even if you're on a call (scheduled tests wait until calls end, but this one doesn't). It shows as *Speed Test Running…* and is disabled until the test finishes. Uses real bandwidth (roughly 20 s at full speed), so avoid it on metered connections and during calls. |
| **VPN Exit IPs…** | Edit the list of expected VPN exit IPs and CIDR ranges. |
| **Trust Current IP as VPN Exit** | Adds the current public IP to the list after you confirm. Only shown when the current IP isn't already trusted. **Only use it while connected to your VPN.** |
| **Launch at Login** | Toggles starting at login. Shows an *On* badge when enabled. |
| **Quit** (⌘Q) | Quits the app. |

**Reading the grade at a glance:**

- **A or B:** go ahead with your call.
- **C:** usable, but if it's an important call, consider moving closer to the router or switching networks.
- **D or F:** expect problems. Check which metric is in bold in the dropdown. Packet loss or jitter often points to weak Wi-Fi or a congested network. High latency often points to a distant VPN server.

---

## Configuration

Settings that don't have a menu item can be changed with `defaults`. The app reads them at launch, so restart it afterwards.

**Change the probe target** (default `1.1.1.1`, Cloudflare's DNS). Use a stable, highly available host beyond your VPN that answers ICMP echo:

```bash
defaults write local.netqualitybar pingTarget 9.9.9.9
```

**Change how often the speed test runs**, in minutes (default `30`):

```bash
defaults write local.netqualitybar speedTestIntervalMinutes 60
```

**See all current settings**, including your expected exit IPs:

```bash
defaults read local.netqualitybar
```

**Clear the expected exit IP list:**

```bash
defaults delete local.netqualitybar expectedExitIPs
```

**Reset everything to defaults:**

```bash
defaults delete local.netqualitybar
```

| Key | Type | Default | Meaning |
|---|---|---|---|
| `pingTarget` | string | `1.1.1.1` | Host that latency, jitter and loss probes are sent to |
| `speedTestIntervalMinutes` | number | `30` | Minutes between automatic speed tests |
| `expectedExitIPs` | array of strings | empty | Expected VPN exit IPs and CIDR ranges (normally edited from the menu) |
| `trustedDNSResolvers` | array of strings | empty | DNS resolver IPs and CIDR ranges that pass the leak check besides the exit IPs (edited from **Leak Check Settings…**) |
| `expectedTimeZone` | string | not set | Time zone the Mac should report, e.g. `America/Chicago` (edited from **Leak Check Settings…**) |

---

## Uninstalling

1. Turn off **Launch at Login** in the dropdown, if you enabled it.
2. Choose **Quit**.
3. Delete the app and its settings:

```bash
rm -rf /Applications/NetQualityBar.app
```

```bash
defaults delete local.netqualitybar
```

---

## Architecture

The project is a Swift Package with three targets. All scoring logic is kept in a pure Foundation module with no UI, so it can be tested in isolation.

```mermaid
flowchart LR
    subgraph System["macOS tools & services"]
        PING["/sbin/ping"]
        NQ["/usr/bin/networkQuality"]
        IP["Public IP services<br/>(ipify, AWS checkip, icanhazip)"]
        NW["NWPathMonitor<br/>+ wake notifications"]
    end

    subgraph App["NetQualityBar (AppKit + SwiftUI)"]
        PM[PingMonitor]
        ST[SpeedTester]
        VV[VPNVerifier]
        LC[LeakChecker]
        MON["Monitor<br/>(ObservableObject)"]
        UI["AppDelegate<br/>status item + menu<br/>MetricsView / ScoreHeaderView"]
    end

    subgraph Core["NetQualityCore (pure Swift, tested)"]
        RS["RollingStats<br/>median · p95 · jitter · loss"]
        SC["Scoring<br/>thresholds · weights · cap · grade"]
        HY[Hysteresis]
        IPM[IPMatcher]
        LR[LeakRules]
    end

    PING --> PM --> MON
    NQ --> ST --> MON
    IP --> VV --> MON
    NW --> MON
    MON --> RS --> SC --> HY --> MON
    VV --> IPM
    IP --> LC --> LR
    LC --> MON
    MON --> UI
```

### Project layout

```
network_quality_mac_app/
├── Package.swift                         # SwiftPM manifest: 3 targets, macOS 13+
├── build.sh                              # test → build → bundle → sign → (install)
├── Resources/
│   └── Info.plist                        # bundle metadata; LSUIElement = menu bar only
├── Sources/
│   ├── NetQualityCore/                   # pure logic, no UI: fully unit-tested
│   │   ├── Scoring.swift                 # metric thresholds, weights, weakest-link cap, grades
│   │   ├── RollingStats.swift            # median, p95, jitter, loss, Hysteresis
│   │   ├── IPMatcher.swift               # IPv4/IPv6 + CIDR matching via inet_pton
│   │   ├── LeakCheck.swift               # leak check rules and report, menu bar shield state
│   │   └── MenuBarShield.swift           # what the menu bar shield shows: letter, outline, badge
│   ├── NetQualityBar/                    # the app
│   │   ├── main.swift                    # entry point + debug flags
│   │   ├── AppDelegate.swift             # status item, menu, settings dialogs, login item
│   │   ├── Monitor.swift                 # central state: timers, windows, score pipeline
│   │   ├── PingMonitor.swift             # long-running /sbin/ping process + output parser
│   │   ├── SpeedTester.swift             # wraps /usr/bin/networkQuality (JSON)
│   │   ├── MicActivity.swift             # CoreAudio check: is any microphone in use?
│   │   ├── VPNVerifier.swift             # public IP lookups + exit-IP comparison
│   │   ├── LeakChecker.swift             # gathers leak check inputs (IPv6, DNS, Wi-Fi, location, time zone)
│   │   ├── Notifier.swift                # macOS notifications for new failures
│   │   ├── MetricsView.swift             # SwiftUI views embedded in the NSMenu
│   │   └── ShieldImage.swift             # draws the menu bar shield (template image) + icon sheet
│   └── SelfTest/
│       └── main.swift                    # self-test runner for NetQualityCore
├── macOS_menu_bar_network_monitor_spec.md   # product specification
└── network-quality-scoring.md               # scoring model specification
```

### Key components

- **`PingMonitor`** runs one long-lived `/sbin/ping -n -i 0.5 -W 2000 <target>` process and parses its line-buffered output. Each probe becomes a `ProbeSample` (`date`, `rttMs?`, where `nil` means lost). Probes are matched by `icmp_seq`, so a reply that arrives after its timeout updates the existing sample instead of creating a duplicate. Samples older than 5 minutes are pruned.
- **`Monitor`** is the `@MainActor` `ObservableObject` at the centre of the app. Every 5 s it takes the 5-minute and 60-second windows of probes (excluding speed-test periods), computes the `Metrics`, scores them and runs the result through `Hysteresis`. It also schedules speed tests (holding scheduled ones back while a microphone is in use) and VPN checks, and reacts to `NWPathMonitor` path changes and wake from sleep.
- **`SpeedTester`** runs Apple's `networkQuality` on a background queue and parses `dl_throughput` and `ul_throughput` from its JSON output.
- **`MicActivity`** asks CoreAudio whether any audio input device is running in any process (`kAudioDevicePropertyDeviceIsRunningSomewhere`). This is the call detector that keeps speed tests out of meetings. It reads device state only, so it needs no microphone permission and never captures audio.
- **`VPNVerifier`** uses an ephemeral, cache-free `URLSession` with a 6 s timeout to query the IP services, validates each response as a real IP address and compares it with the expected list.
- **`LeakChecker`** gathers the leak check inputs (IPv6 lookups, the DNS whoami lookup with a timeout, CoreWLAN, CoreLocation, the time zone settings) and hands them to **`LeakRules`** in `NetQualityCore`, which decides pass, fail or unconfirmed.
- **`Scoring`**, **`RollingStats`**, **`Hysteresis`** and **`IPMatcher`** are pure, deterministic functions and value types in `NetQualityCore`. They have no timers, no I/O and no UI, which is what makes them easy to test.
- **The UI** is an `NSStatusItem` with an `NSMenu`. The score header and metrics grid are SwiftUI views hosted in `NSHostingView` menu items, so the dropdown keeps native menu behaviour (keyboard navigation, separators, ⌘Q) while the custom parts stay declarative. The menu bar icon is drawn in code by `ShieldImage` from the state in `MenuBarShield`, and marked as a template image so it follows the system appearance automatically.

---

## Testing

The scoring engine has a self-test suite in [`Sources/SelfTest/main.swift`](Sources/SelfTest/main.swift). It runs automatically at the start of every `./build.sh`, and a failing test stops the build. To run it on its own:

```bash
swift run -c release SelfTest
```

It covers:

| Test | What it checks |
|---|---|
| `goodVPNCallScoresAPlus` | A typical good VPN connection scores 98 (A+); 97.5 rounds up |
| `weightsSumTo100` | The metric weights always add up to 100% |
| `mixedConditionsScoreGood` | A realistic mixed case scores 82 (B−) |
| `thresholdsAreInclusive` | Every threshold boundary for every metric (e.g. 50 ms → 100, 50.1 ms → 90) |
| `latencySpikesArePenalised` | The p95 spike penalty is applied, and only when both conditions hold |
| `weakestLinkLimitsGrade` | One bad metric caps the overall grade, and the right metric is named |
| `recentLossBurstIsNotDiluted` | A short loss burst is caught by the 60 s window even when the 5 min average looks fine |
| `missingThroughputIsProvisionalNotZero` | Missing speed-test data gives a provisional score, not a penalty |
| `missingCoreMetricIsUnavailable` | Missing latency, loss or jitter gives no score rather than a wrong one |
| `totalLossIsZero` | A connection with no replies scores 0 (F) |
| `gradeBoundaries` | Every score-to-grade boundary (96/97, 92/93, … 59/60) |
| `rollingStats` | Median, nearest-rank p95, jitter and loss calculations |
| `hysteresisDelaysChanges` | The displayed score drops after 15 s and rises after 30 s, not sooner |
| `ipMatching` | IPv4, IPv6 and CIDR matching, including invalid entries and prefix edge cases |
| `leakIPv6` | IPv6 passes with no connectivity or an expected exit, fails otherwise; global-address detection |
| `leakDNS` | Resolvers pass when they're an exit or trusted, fail otherwise, and are unconfirmed when nothing is configured |
| `leakInterfaces` | Wired-only passes; Wi-Fi, cellular or a non-wired primary link fails |
| `leakLocalSettings` | Wi-Fi, Location Services and time zone rules, including automatic time zone |
| `shieldIcon` | Which shield shows for each VPN and leak state, including while a lookup is in progress |
| `menuBarShield` | The letter shown for each grade (+/− dropped, `–` with no grade); faded outline only when not verified through the VPN; badge only for a leak |
| `leakReportSummary` | Failure and pass counts of a leak report |

> **Why a custom runner instead of XCTest?** XCTest ships with the full Xcode app, not the Command Line Tools. A small executable test target keeps the project buildable and testable with nothing more than `xcode-select --install`.

---

## Debugging aids

The app binary accepts three flags that are useful during development:

**Render the menu bar icon in every state.** This draws every VPN state at every grade on light and dark menu bars, at 3×, and writes a PNG. It's how [`docs/images/menu-bar-icons.png`](docs/images/menu-bar-icons.png) is made:

```bash
.build/release/NetQualityBar --icon-sheet docs/images/menu-bar-icons.png
```

**Render the dropdown to an image.** This runs the real monitor for N seconds (default 40), renders the dropdown to a PNG and prints the raw metrics, score and VPN state:

```bash
.build/release/NetQualityBar --snapshot out.png 40
```

**Check the menu layout.** This prints the size of each custom dropdown view. A `0x0` view would be invisible in the menu:

```bash
.build/release/NetQualityBar --menu-check
```

---

## Privacy and network usage

VPN Network Quality Monitor has **no analytics, no telemetry, no accounts and no server of its own**. Everything is computed locally. Settings are stored in the standard macOS preferences (`local.netqualitybar`) and nothing else is written to disk.

These are the only network requests it makes:

| Destination | Why | How often | Data used |
|---|---|---|---|
| Probe target (default `1.1.1.1`) | ICMP echo for latency, jitter and loss | 2 small packets per second | ≈ 0.1 KB/s |
| `api.ipify.org`, `checkip.amazonaws.com` (`icanhazip.com` as fallback) | Find your public IP for VPN verification | Every 60 s and on network change | A few hundred bytes per check |
| `api6.ipify.org`, `ipv6.icanhazip.com` | Leak check: does IPv6 reach the internet? | With every VPN check | A few hundred bytes per check |
| `whoami.akamai.net` (a DNS lookup) | Leak check: which resolver answers your DNS? | With every VPN check | One DNS query |
| Apple's `networkQuality` servers | Throughput test | Every 30 min by default (held back while a microphone is in use), or on demand | Depends on your connection speed: up to 20 s at full speed in each direction |

Because the speed test uses real bandwidth, consider increasing `speedTestIntervalMinutes` on metered or capped connections such as a phone hotspot.

---

## Design decisions and trade-offs

- **Weighting for calls, not benchmarks.** Packet loss alone carries more weight (35%) than upload and download combined (15%). A connection that is great for downloads can be bad for calls, and the grade should reflect what the user actually cares about.
- **A weakest-link cap instead of only a weighted average.** Averages hide problems. The cap makes sure the grade never says "Very good" when one metric will clearly be noticed on a call.
- **Two packet-loss windows.** One window can't both catch a short burst and ignore a single unlucky probe. Scoring both a long and a short window, and taking the worse result, does both.
- **Asymmetric hysteresis.** Warn about drops fast (15 s), confirm recoveries more slowly (30 s). A grade that flaps between B and C every few seconds would teach the user to ignore it.
- **Missing data counts as unknown, not zero.** Penalising a metric that simply hasn't been measured would make the first minute after launch, or after every network change, look like a bad connection.
- **Verify the VPN by its outcome, not its claim.** The public IP the internet sees is ground truth. Two independent services must agree, so one bad response can't produce a false "verified".
- **Don't let the measurement hurt the thing being measured.** Scheduled speed tests wait until no microphone is in use, because a test that saturates the link mid-call would cause exactly the glitches the app is meant to warn about.
- **Use built-in system tools.** `/sbin/ping` and `/usr/bin/networkQuality` are on every Mac, need no root and need no third-party speed-test service or SDK. The app has **zero dependencies**.
- **Monochrome menu bar.** Colour in the menu bar is distracting and clashes with system icons. Colour is kept for the dropdown, where it helps tell metrics apart at a glance.
- **One icon, three signals.** The menu bar shows a single shield. The letter inside answers "how good is the connection?", the outline answers "is my traffic going through the VPN?" (solid or faded) and a badge flags a failed leak check. The letter stays readable in every state, so a bad grade is never hidden behind a VPN warning.
- **Letter in the menu bar, detail in the dropdown.** "B" is quicker to read than "88" and doesn't suggest false precision; the +/− and the exact number are one click (or a hover) away.

---

## Limitations

- **The grade estimates likely call quality; it doesn't guarantee it.** Zoom, Teams and Google Meet adapt their bitrate and use their own servers and routes, which may behave differently from the probe target.
- **ICMP isn't call traffic.** Some networks treat ICMP differently from UDP media traffic (rate limiting or de-prioritising it), which can make loss or latency look worse or better than calls actually experience.
- **It is for awareness, not diagnosis.** The app tells you *that* the connection is degraded and *which metric* is the problem, but not *where* along the path. The cause may be something you can't fix.
- **VPN verification depends on your exit-IP list.** If your provider changes its exit IP ranges, you will need to update the list. The app can't know a VPN's IPs without being told.
- **The leak check covers this Mac, not the router.** It can't test the router's kill switch without taking the tunnel down, and it can't see the router's own traffic. See [Leak check](#leak-check).
- **The DNS check sees one resolver at a time.** macOS caches the whoami answer for its TTL, so a DNS change can take a few minutes to show.
- **The speed test uses real bandwidth**, and the most recent result is reused until the next test, so throughput can be up to 30 minutes old (by default), or longer during a long call, because scheduled tests wait for the microphone to go idle.
- **Call detection is microphone-based.** Any app using a microphone (dictation, a voice memo, a meeting where you're only listening with a muted but still-open mic) also holds back speed tests; a call in a listen-only app that never opens the microphone won't.
- **Not notarised.** The app is ad-hoc signed for local use; see [the note on Gatekeeper](#a-note-on-gatekeeper).

---

## Further reading

- [`network-quality-scoring.md`](network-quality-scoring.md): the full scoring model specification, with rationale for every threshold.
- [`macOS_menu_bar_network_monitor_spec.md`](macOS_menu_bar_network_monitor_spec.md): the original product specification for the app.
