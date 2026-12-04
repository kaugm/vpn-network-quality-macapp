# macOS Menu Bar Network Monitor

## 1. Overview

A lightweight, minimalist native macOS menu bar application that
provides immediate visibility into:

-   Whether network traffic is being routed through the VPN.
-   Overall connection quality through a single **Network Quality
    Score**.
-   The five underlying performance metrics through a simple dropdown.

The app should prioritize simplicity, glanceability, and minimal
resource consumption.

## 2. Menu Bar UI

The menu bar displays two elements side by side.

### A. VPN Status Icon

A visual indicator showing whether traffic is verified as exiting
through the VPN.

  -----------------------------------------------------------------------
  State                   Suggested icon          Meaning
  ----------------------- ----------------------- -----------------------
  Protected               `shield-check`          Traffic is verified as
                                                  exiting through the VPN

  Unprotected             `shield-alert`          Traffic is not verified
                                                  as exiting through the
                                                  VPN

  Checking / Unknown      `shield-question` or    VPN routing status is
                          `shield`                being checked or cannot
                                                  be confirmed
  -----------------------------------------------------------------------

Suggested status colors:

-   **Green:** Protected.
-   **Red:** Unprotected.
-   **Yellow:** Verification pending or inconclusive.

The app should not treat the VPN client merely reporting "Connected" as
sufficient proof. The status should reflect whether the laptop's
externally observed public IP matches the expected VPN exit IP.

### B. Network Quality Score

Displayed immediately to the right of the VPN status icon.

Example:

`[shield-check] 92`

The score represents overall internet connection quality, based on five
underlying metrics:

1.  Latency
2.  Packet Loss
3.  Upload Speed
4.  Jitter
5.  Download Speed

The score should be easy to understand at a glance. The exact scoring
formula and metric weights are defined in the file: `network-quality-scoring.md`.

## 3. Dropdown UI

Clicking the menu bar app opens a small, simple dropdown displaying the
five individual metrics that contribute to the Network Quality Score.

Example:

  Metric             Example value
  ---------------- ---------------
  Latency                    42 ms
  Packet Loss                   0%
  Upload Speed             18 Mbps
  Jitter                      4 ms
  Download Speed           85 Mbps

Values above are illustrative only.

The dropdown should:

-   Display all five metrics clearly, with units.
-   Keep the layout compact and easy to scan.
-   Make it easy to identify which metric is degrading overall
    connection quality.
-   Update metrics automatically without requiring the user to run a
    manual speed test.

## 4. Core Requirements

-   **Minimal menu bar footprint:** Show only the VPN status icon and
    Network Quality Score.
-   **Clear VPN state:** Distinguish verified protection from
    unprotected and unknown states.
-   **Single quality score:** Summarize the five network metrics in one
    glanceable number.
-   **Metric transparency:** Make all five component metrics visible in
    the dropdown.
-   **Automatic monitoring:** Refresh measurements in the background.

## 5. Open Design Decisions

-   Define the Network Quality Score formula and relative weighting of
    the five metrics.
-   Define thresholds and colors for good, degraded, and poor network
    quality.
-   Choose measurement intervals for latency, packet loss, jitter, and
    throughput.
-   Define how the expected VPN exit IP is determined and how VPN
    routing is verified.
