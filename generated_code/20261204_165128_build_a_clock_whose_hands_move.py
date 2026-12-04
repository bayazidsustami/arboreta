import json
import math
import time
import urllib.request
from datetime import datetime
import tkinter as tk

# Coordinates for Mecklenburg County, VA; falls back smoothly to simulated AQI if offline
LAT, LON = 36.68, -78.37
WIDTH, HEIGHT = 820, 820
NEWSPRINT_BG = (242, 232, 207)  # Warm aged newsprint RGB
REFRESH_INTERVAL_MS = 25


def rgb_to_hex(rgb):
    return f"#{rgb[0]:02x}{rgb[1]:02x}{rgb[2]:02x}"


def blend_toward_newsprint(rgb, alpha=0.012):
    return tuple(
        int(round(rgb[i] + (NEWSPRINT_BG[i] - rgb[i]) * alpha)) for i in range(3)
    )


class AQIStream:
    """Fetches real-time US AQI from Open-Meteo with deterministic fallback."""

    def __init__(self, lat=LAT, lon=LON):
        self.lat = lat
        self.lon = lon
        self.aqi = 42.0
        self.pm25 = 10.0
        self.last_fetch = 0.0
        self.status = "simulating"

    def poll(self):
        now = time.monotonic()
        if now - self.last_fetch < 60.0 and self.last_fetch != 0.0:
            return self.aqi, self.pm25
        self.last_fetch = now
        url = (
            f"[https://air-quality-api.open-meteo.com/v1/air-quality](https://air-quality-api.open-meteo.com/v1/air-quality)"
            f"?latitude={self.lat}&longitude={self.lon}&current=us_aqi,pm2_5"
        )
        try:
            with urllib.request.urlopen(url, timeout=2.5) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                cur = data.get("current", {})
                if "us_aqi" in cur and cur["us_aqi"] is not None:
                    self.aqi = max(5.0, min(300.0, float(cur["us_aqi"])))
                if "pm2_5" in cur and cur["pm2_5"] is not None:
                    self.pm25 = max(0.5, min(150.0, float(cur["pm2_5"])))
                self.status = "live AQI"
        except Exception:
            # Gentle breathing oscillation when offline or sandboxed
            self.aqi = 45.0 + 22.0 * math.sin(now * 0.08) + 8.0 * math.cos(now * 0.03)
            self.pm25 = 8.0 + 5.0 * math.sin(now * 0.06)
            self.status = "simulated AQI"
        return self.aqi, self.pm25


class LissajousNewsprintClock:
    def __init__(self, root):
        self.root = root
        self.root.title("Lissajous AQI Newsprint Clock")
        self.root.resizable(False, False)

        # PhotoImage backing lets us age ink trails into newsprint without flicker
        self.paper = tk.PhotoImage(width=WIDTH, height=HEIGHT)
        self.canvas = tk.Canvas(
            root, width=WIDTH, height=HEIGHT, highlightthickness=0, bd=0
        )
        self.canvas.pack()
        self.canvas.create_image(0, 0, anchor="nw", image=self.paper)

        # Build a color lookup table for fast pixel writes
        self.palette = {
            "paper": rgb_to_hex(NEWSPRINT_BG),
            "hour": "#2b241d",
            "minute": "#8f2d1e",
            "second": "#245566",
            "faint": "#b8a88a",
        }
        self._fill_paper()

        self.aqi_stream = AQIStream()
        self.minute_knot_seed = -1
        self.prev_points = {}
        self.trail_pixels = {}  # (x, y) -> [r, g, b]

        self._tick()

    def _fill_paper(self):
        hex_bg = self.palette["paper"]
        row = "{" + " ".join([hex_bg] * WIDTH) + "}"
        self.paper.put(" ".join([row] * HEIGHT))

    def _lissajous_point(self, t_norm, amp_x, amp_y, freq_x, freq_y, phase):
        cx, cy = WIDTH * 0.5, HEIGHT * 0.5
        angle = 2.0 * math.pi * t_norm
        x = cx + amp_x * math.sin(freq_x * angle + phase)
        y = cy + amp_y * math.sin(freq_y * angle)
        return x, y

    def _stamp_segment(self, x0, y0, x1, y1, color_rgb, radius=1):
        steps = max(int(math.hypot(x1 - x0, y1 - y0)) * 2, 1)
        for s in range(steps + 1):
            u = s / steps
            px = int(round(x0 + (x1 - x0) * u))
            py = int(round(y0 + (y1 - y0) * u))
            for dy in range(-radius, radius + 1):
                for dx in range(-radius, radius + 1):
                    if dx * dx + dy * dy <= radius * radius + 0.35:
                        nx, ny = px + dx, py + dy
                        if 0 <= nx < WIDTH and 0 <= ny < HEIGHT:
                            # Subtle newsprint grain jitter
                            jitter = ((nx * 73856093) ^ (ny * 19349663)) % 9 - 4
                            rgb = tuple(
                                max(0, min(255, color_rgb[c] + jitter)) for c in range(3)
                            )
                            self.trail_pixels[(nx, ny)] = list(rgb)
                            self.paper.put(rgb_to_hex(rgb), to=(nx, ny))

    def _fade_newsprint(self):
        # Gradually pull aged ink strokes back toward warm newsprint
        expired = []
        for (x, y), rgb in self.trail_pixels.items():
            faded = blend_toward_newsprint(rgb, alpha=0.014)
            dr = abs(faded[0] - NEWSPRINT_BG[0])
            dg = abs(faded[1] - NEWSPRINT_BG[1])
            db = abs(faded[2] - NEWSPRINT_BG[2])
            if dr + dg + db < 6:
                self.paper.put(self.palette["paper"], to=(x, y))
                expired.append((x, y))
            else:
                self.trail_pixels[(x, y)] = list(faded)
                self.paper.put(rgb_to_hex(faded), to=(x, y))
        for key in expired:
            del self.trail_pixels[key]

    def _draw_knot_preview(self, knot_order, phase_shift, aqi_norm):
        # Draw a delicate under-print of the active minute's closed Lissajous knot
        samples = 240
        pts = []
        for i in range(samples + 1):
            t = i / samples
            x, y = self._lissajous_point(
                t,
                amp_x=270,
                amp_y=270,
                freq_x=knot_order,
                freq_y=knot_order + 1 + round(aqi_norm * 2),
                phase=phase_shift,
            )
            pts.append((x, y))
        for i in range(samples):
            x0, y0 = pts[i]
            x1, y1 = pts[i + 1]
            self._stamp_segment(x0, y0, x1, y1, (206, 193, 167), radius=0)

    def _tick(self):
        now = datetime.now()
        aqi, pm25 = self.aqi_stream.poll()
        aqi_norm = max(0.0, min(1.0, (aqi - 10.0) / 140.0))

        # Each minute shifts the geometric knot structure and phase
        minute_key = now.year * 525600 + now.timetuple().tm_yday * 1440 + now.hour * 60 + now.minute
        knot_order = 2 + (now.minute % 5)
        phase_shift = (now.minute * 0.37) + aqi_norm * math.pi

        if minute_key != self.minute_knot_seed:
            self.minute_knot_seed = minute_key
            self.prev_points.clear()
            self._draw_knot_preview(knot_order, phase_shift, aqi_norm)

        self._fade_newsprint()

        # Fractional time positions for smooth closed-loop traversal
        sec_frac = (now.second + now.microsecond / 1_000_000.0) / 60.0
        min_frac = (now.minute + sec_frac) / 60.0
        hour_frac = ((now.hour % 12) + min_frac) / 12.0

        # AQI modulates knot harmonic complexity and lobe excursion
        harmonic_twist = 1.0 + aqi_norm * 2.5
        hands = [
            (
                "hour",
                self._lissajous_point(
                    hour_frac,
                    155 + 25 * aqi_norm,
                    155 + 25 * aqi_norm,
                    2,
                    3,
                    phase_shift * 0.5,
                ),
                (43, 36, 29),
                2,
            ),
            (
                "minute",
                self._lissajous_point(
                    min_frac,
                    255 + 30 * aqi_norm,
                    255 + 30 * aqi_norm,
                    knot_order,
                    knot_order + 1,
                    phase_shift,
                ),
                (143, 45, 30),
                2,
            ),
            (
                "second",
                self._lissajous_point(
                    sec_frac,
                    310,
                    310,
                    knot_order + 2,
                    knot_order + 3 + harmonic_twist * 0.2,
                    phase_shift + sec_frac * math.pi,
                ),
                (36, 85, 102),
                1,
            ),
        ]

        self.canvas.delete("hand_overlay")
        cx, cy = WIDTH * 0.5, HEIGHT * 0.5

        for name, (hx, hy), col_rgb, rad in hands:
            if name in self.prev_points:
                px, py = self.prev_points[name]
                self._stamp_segment(px, py, hx, hy, col_rgb, radius=rad)
            self.prev_points[name] = (hx, hy)

            # Render active hand linkage and bob from center to current Lissajous point
            self.canvas.create_line(
                cx,
                cy,
                hx,
                hy,
                fill=rgb_to_hex(col_rgb),
                width=2 if name != "second" else 1,
                dash=(4, 3) if name == "second" else (),
                tags="hand_overlay",
            )
            r_bob = 7 if name == "hour" else (6 if name == "minute" else 4)
            self.canvas.create_oval(
                hx - r_bob,
                hy - r_bob,
                hx + r_bob,
                hy + r_bob,
                fill=rgb_to_hex(col_rgb),
                outline=self.palette["paper"],
                width=1,
                tags="hand_overlay",
            )

        # Print-style header and telemetry readout on the newsprint margin
        time_str = now.strftime("%H:%M:%S")
        info_str = (
            f"{time_str}   |   {self.aqi_stream.status.upper()}: AQI {aqi:.0f} "
            f"(PM2.5 {pm25:.1f} µg/m³)   |   KNOT {knot_order}:{knot_order + 1}"
        )
        self.canvas.create_text(
            WIDTH * 0.5,
            26,
            text=info_str,
            fill="#3a3127",
            font=("Courier", 11, "bold"),
            tags="hand_overlay",
        )
        self.canvas.create_text(
            WIDTH * 0.5,
            HEIGHT - 22,
            text="Closed Lissajous trajectories fade slowly into aged newsprint",
            fill="#6e5f4d",
            font=("Georgia", 10, "italic"),
            tags="hand_overlay",
        )

        self.root.after(REFRESH_INTERVAL_MS, self._tick)


def main():
    root = tk.Tk()
    LissajousNewsprintClock(root)
    root.mainloop()


if __name__ == "__main__":
    main()