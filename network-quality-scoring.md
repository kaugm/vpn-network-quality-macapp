# Network Quality Score

A lightweight scoring model for assessing whether an internet connection
is suitable for work video calls over a VPN.

The goal is **situational awareness**, not troubleshooting: provide one
glanceable grade that indicates when call quality may be affected and
when relocating may be worthwhile.

## 1. Metrics and weights

Convert each metric into a score from 0 to 100, then calculate a
weighted average. Weights are tuned for real-time video through a VPN:
packet loss and jitter break calls more often than raw latency does, and
bandwidth only matters up to what a call actually uses.

  Metric                Weight   Why it matters
  --------------------- -------- ------------------------------------------
  Packet loss           35%      Frozen video, robotic or dropped audio
  Latency (RTT)         25%      Conversational delay, talking over others
  Jitter                25%      Choppy audio; jitter buffers add delay
  Upload throughput     10%      Sending camera video and screen sharing
  Download throughput    5%      Receiving other participants' video

**Formula**

``` text
weighted_score =
    latency_score     * 0.25 +
    packet_loss_score * 0.35 +
    jitter_score      * 0.25 +
    upload_score      * 0.10 +
    download_score    * 0.05
```

Round half up to a whole number (93.5 → 94), then apply the
weakest-link cap (section 4) and assign a letter grade.

## 2. Individual metric scores

Use the first matching threshold in each table (from best to worst).

### Latency (median round-trip time, last 60 s)

Video calls feel natural up to ~150 ms RTT and stay usable up to
~250 ms. 50–100 ms is normal through a VPN.

  RTT          Score
  ----------- -------
  ≤ 50 ms         100
  ≤ 100 ms         90
  ≤ 150 ms         75
  ≤ 200 ms         55
  ≤ 300 ms         30
  ≤ 400 ms         10
  \> 400 ms         0

**Spike penalty:** if the 95th-percentile RTT is more than 2× the median
*and* at least 30 ms above it, subtract 10 points (minimum 0). Spikes
cause freezes and talk-over even when the median looks fine. Needs at
least 20 replies in the window.

### Packet loss

Two windows are scored and the **lower** score is used:

**Last 5 minutes** (steady loss):

  Packet loss       Score
  ----------------- -------
  0%                    100
  \> 0% to 0.1%          90
  \> 0.1% to 0.5%        75
  \> 0.5% to 1%          50
  \> 1% to 2%            25
  \> 2% to 3%            10
  \> 3%                   0

**Last 60 seconds** (bursts that the 5-minute average dilutes; e.g.
10 s at 20% loss is only 0.67% over 5 minutes). Probes go out every
0.5 s, so one lost probe is ~0.8% of this window; the steps are looser
to avoid reacting to a single loss. Needs at least 10 probes.

  Packet loss   Score
  ------------- -------
  ≤ 2%              100
  ≤ 5%               75
  ≤ 10%              50
  \> 10%             10

### Jitter (mean change between consecutive RTTs, last 60 s)

Conferencing apps absorb ~20–30 ms of jitter in their buffers.

  Jitter      Score
  ---------- -------
  ≤ 10 ms        100
  ≤ 20 ms         90
  ≤ 30 ms         75
  ≤ 50 ms         50
  ≤ 75 ms         25
  \> 75 ms         0

### Upload throughput

A 1080p call sends ~3–4 Mbps, 720p ~1.5–2.5 Mbps. More than ~5 Mbps
doesn't improve a call.

  Upload speed   Score
  -------------- -------
  ≥ 5 Mbps           100
  ≥ 3 Mbps            90
  ≥ 2 Mbps            75
  ≥ 1.5 Mbps          50
  ≥ 1 Mbps            25
  \< 1 Mbps            0

### Download throughput

Gallery view with several HD streams uses a few Mbps.

  Download speed   Score
  ---------------- -------
  ≥ 10 Mbps            100
  ≥ 5 Mbps              90
  ≥ 3 Mbps              75
  ≥ 2 Mbps              50
  ≥ 1 Mbps              25
  \< 1 Mbps              0

Throughput comes from an occasional speed test, not a continuous one.
Pings sent during a speed test (plus 3 s afterwards) are left out of
latency, jitter and loss, because the test itself saturates the link.

## 3. Convert the score to a letter grade

  Score     Grade   Interpretation
  --------- ------- ----------------
  97–100    A+      Excellent
  93–96     A       Excellent
  90–92     A−      Excellent
  87–89     B+      Very good
  83–86     B       Good
  80–82     B−      Good
  77–79     C+      Acceptable
  73–76     C       Acceptable
  70–72     C−      Marginal
  67–69     D+      Poor
  63–66     D       Poor
  60–62     D−      Poor
  0–59      F       Unacceptable

## 4. Weakest-link cap

A call is only as good as its worst metric: perfect latency doesn't make
up for choppy audio. A weighted average alone lets one bad metric hide
(40 ms jitter with everything else perfect would average to 88, B+).
So after the weighted score is calculated, the **lowest individual
metric score** limits the overall score:

  Worst metric score   Maximum overall score
  -------------------- -----------------------------------
  90–100               no limit
  75                   89 (B+, Very good)
  50–55                79 (C+, Acceptable)
  25–30                72 (C−, Marginal)
  10                   66 (D, Poor)
  0                    59 (F, Unacceptable)

This replaces the earlier fixed caps and covers them: packet loss
above 3%, RTT above 400 ms, jitter above 75 ms or upload below 1 Mbps
all score 0 and so cap the grade at F. The dropdown names the metric
that limited the grade.

## 5. Measurement and display behavior

-   Measure latency, packet loss, and jitter continuously or at short
    intervals (for example, every 5--10 seconds).
-   Base the displayed grade on a rolling window (for example, the most
    recent 60 seconds), rather than a single sample.
-   Measure the path **through the VPN to a destination beyond the
    VPN**. This better represents the connection used by conferencing
    apps.
-   Optionally measure the VPN gateway separately to help distinguish
    tunnel-to-gateway problems from problems farther upstream.
-   Run upload/download throughput tests periodically or on demand, not
    continuously.
-   Use hysteresis: require degradation to persist for a short period
    before lowering the displayed grade, and require sustained recovery
    before raising it. This prevents rapid grade-flapping.
-   Show the overall grade prominently; expose the five measurements and
    their individual scores in the expanded view.

## 6. Important implementation notes

1.  **Treat missing measurements as unknown, not as zero.** If a metric
    cannot be measured, show the grade as provisional or unavailable
    rather than silently penalizing it.
2.  **Use a consistent measurement target.** Latency, loss, and jitter
    depend on the destination and route. A stable target beyond the VPN
    makes comparisons more meaningful.
3.  **Interpret packet loss over a meaningful sample.** A single lost
    probe should not cause an immediate grade collapse; calculate loss
    over the rolling window.
4.  **Don't overinterpret the letter grade.** It is an indicator of
    likely network quality, not a guarantee of how Zoom, Teams, or
    Google Meet will perform. Conferencing platforms may adapt video
    quality to available bandwidth and network conditions.
5.  **The grade is for awareness, not diagnosis.** It should tell the
    user when the connection is degraded, without implying that the user
    can fix the underlying cause.

## 7. Examples

Good VPN connection:

  Metric          Measurement   Metric score
  ------------- ------------- --------------
  Latency               70 ms             90
  Packet loss              0%            100
  Jitter                 8 ms            100
  Upload              10 Mbps            100
  Download            50 Mbps            100

``` text
90 * 0.25 + 100 * 0.35 + 100 * 0.25 + 100 * 0.10 + 100 * 0.05 = 97.5
```

Rounded score: **98/100 — A+, Excellent**.

One bad metric: 20 ms latency, no loss, plenty of bandwidth, but 40 ms
jitter (score 50). Weighted score 87.5 → 88, but the weakest-link cap
limits it to **79/100 — C+, Acceptable**, matching the choppy audio
you'd hear.

------------------------------------------------------------------------

Collect real measurements during normal work calls and adjust
thresholds if the grade doesn't match how calls actually feel.
