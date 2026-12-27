// 噴水を、機械にじかに載せて測る (bench.rb が build する): native <herd|slow|while> <粒の数> <コマ> <記憶の directory>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
void web_reset(uint32_t *dev, int herd_off);
void web_words(uint32_t at, uint32_t n, const uint32_t *w);
int web_count(uint32_t from, uint32_t to, uint32_t n);
int web_frame(void);
uint32_t web_sum(void);
static void load(const char *dir, const char *name) {
  char path[512];
  snprintf(path, sizeof path, "%s/%s.bin", dir, name);
  FILE *f = fopen(path, "rb");
  if (!f) { perror(path); exit(1); }
  fseek(f, 0, SEEK_END);
  const long n = ftell(f) / 4;
  rewind(f);
  uint32_t *b = malloc((size_t)n * 4);
  if (fread(b, 4, (size_t)n, f) != (size_t)n) exit(1);
  fclose(f);
  for (long i = 0; i < n; i += 2 + 2 * (long)b[i + 1]) web_words(b[i], b[i + 1], b + i + 2);
  free(b);
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec * 1e3 + (double)t.tv_nsec * 1e-6; }
int main(int argc, char **argv) {
  if (argc < 5) return 2;
  const int frames = atoi(argv[3]);
  uint32_t dev[10];
  char path[512];
  snprintf(path, sizeof path, "%s/dev.txt", argv[4]);
  FILE *f = fopen(path, "r");
  for (int i = 0; i < 10; i++) if (!f || fscanf(f, "%u", dev + i) != 1) return 1;
  web_reset(dev, argv[1][0] == 's');
  load(argv[4], "base");
  load(argv[4], argv[1][0] == 'w' ? "while" : "each");
  if (web_count(0, 8 << 20, (uint32_t)atoi(argv[2])) != 1) return 1;
  web_frame(); // 粒を作る分と、初めの 1 コマは測らない
  const double t = now();
  for (int i = 1; i < frames; i++) if (web_frame() != 5) return 1;
  printf("%.6f %u\n", (now() - t) / (frames - 1), web_sum());
  return 0;
}
