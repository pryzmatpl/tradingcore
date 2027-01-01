// Host-side runner for the G11 CPU reference (not part of the ARM image).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "g11_ref.h"

static int hexval(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

int main(int argc, char **argv) {
  const char *in_path = NULL, *out_path = NULL;
  uint32_t ctrl = 0x1F;
  int estop = 0, stale = 0, wd = 0;
  for (int i = 1; i < argc; i++) {
    if (!strncmp(argv[i], "--in=", 5)) in_path = argv[i] + 5;
    else if (!strncmp(argv[i], "--out=", 6)) out_path = argv[i] + 6;
    else if (!strncmp(argv[i], "--ctrl=", 7)) ctrl = (uint32_t)strtoul(argv[i] + 7, NULL, 16);
    else if (!strncmp(argv[i], "--estop=", 8)) estop = atoi(argv[i] + 8);
    else if (!strncmp(argv[i], "--stale=", 8)) stale = atoi(argv[i] + 8);
    else if (!strncmp(argv[i], "--wd=", 5)) wd = atoi(argv[i] + 5);
  }
  if (!in_path || !out_path) {
    fprintf(stderr, "usage: %s --in=file --out=file [--ctrl=hex] [--estop=0/1] [--stale=0/1] [--wd=0/1]\n", argv[0]);
    return 2;
  }
  FILE *fi = fopen(in_path, "r");
  FILE *fo = fopen(out_path, "w");
  if (!fi || !fo) { fprintf(stderr, "open failed\n"); return 2; }
  g11_config_t cfg;
  g11_config_defaults(&cfg);
  cfg.ctrl = ctrl;
  cfg.emergency_stop = estop;
  cfg.feed_stale = stale;
  cfg.watchdog_expired = wd;
  g11_ref_t ref;
  g11_ref_init(&ref, &cfg);
  char line[256];
  uint64_t words[8];
  int n = 0;
  while (fgets(line, sizeof(line), fi)) {
    if (line[0] == '\n' || line[0] == '\0' || line[0] == '#') continue;
    uint64_t v = 0;
    for (const char *p = line; *p && *p != '\n' && *p != '\r' && *p != ' '; p++) {
      int h = hexval(*p);
      if (h < 0) { fprintf(stderr, "bad hex\n"); return 2; }
      v = (v << 4) | (uint64_t)h;
    }
    words[n++] = v;
    if (n == 8) {
      uint64_t out[8];
      g11_ref_process(&ref, words, out);
      for (int i = 0; i < 8; i++) fprintf(fo, "%016llx\n", (unsigned long long)out[i]);
      n = 0;
    }
  }
  fclose(fi);
  fclose(fo);
  return 0;
}
