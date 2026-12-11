#include <stdio.h>
#include <stdlib.h>
#include <math.h>
/*
 * Haiku source:
 *   High winds sweep cold skies, (5)
 *   Pressures shift and stars align, (7)
 *   Night turns on its wheel. (5)
 *
 * Fetches local forecast pressure (hPa) & wind angle (deg) via Open-Meteo
 * (using SF defaults if offline) and renders a shifting ASCII star map.
 */
int main(void) {
  double p = 1016.0, w = 290.0; /* pressure (hPa), wind bearing (deg) */
  FILE *fp = popen("curl -sfm 4 '[https://api.open-meteo.com/v1/forecast?latitude=37.77&longitude=-122.42&current=surface_pressure,wind_direction_10m](https://api.open-meteo.com/v1/forecast?latitude=37.77&longitude=-122.42&current=surface_pressure,wind_direction_10m)'", "r");
  if (fp) {
    char buf[1024], *q;
    size_t n = fread(buf, 1, sizeof(buf) - 1, fp);
    buf[n] = 0;
    pclose(fp);
    if ((q = strstr(buf, "\"surface_pressure\":"))) sscanf(q + 19, "%lf", &p);
    if ((q = strstr(buf, "\"wind_direction_10m\":"))) sscanf(q + 21, "%lf", &w);
  }
  double rad = w * 3.14159265 / 180.0; /* rotate sky by wind direction */
  double drift = (p - 1013.25) * 0.08; /* shear stars by barometric shift */
  int W = 61, H = 21;
  printf("Sky wheel | Pressure: %.1f hPa | Wind: %.0f deg\n", p, w);
  for (int y = 0; y < H; y++) {
    for (int x = 0; x < W; x++) {
      double nx = (x - W / 2.0) / 14.0, ny = (y - H / 2.0) / 6.0;
      double rx = nx * cos(rad) - ny * sin(rad) + drift * sin(ny * 2.0);
      double ry = nx * sin(rad) + ny * cos(rad) + drift * cos(nx * 2.0);
      double v = sin(rx * 3.1) * cos(ry * 2.7) + 0.5 * cos((rx + ry) * 4.3);
      int idx = (int)fabs(sin(floor(rx * 3.0) * 12.9898 + floor(ry * 3.0) * 78.233) * 43758.5453) % 97;
      if (idx == 0 && v > 0.35) putchar('*');
      else if (idx < 3 && v > 0.1) putchar('+');
      else if (idx < 6 && fabs(v) < 0.08) putchar('.');
      else putchar(' ');
    }
    putchar('\n');
  }
  return 0;
}