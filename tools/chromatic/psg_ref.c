#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "psg.h"

psg_cs_token_t PSG_enter_critical(void) { return 0; }
void PSG_exit_critical(psg_cs_token_t token) { (void)token; }

static void reset_psg(void)
{
  memset(&psg, 0, sizeof(psg));
  psg.noise_shift = 0x1FFFF;
  psg.r.volume[0] = psg.r.volume[1] = psg.r.volume[2] = 15;
  psg.r.mixer = 0x38;
  psg.mute_mask = 0x07;
  psg.pan[0] = psg.pan[1] = psg.pan[2] = 8;
}

int main(int argc, char **argv)
{
  if (argc != 3) {
    fprintf(stderr, "usage: psg_ref <script> <samples>\n");
    return 2;
  }
  FILE *fp = fopen(argv[1], "r");
  if (!fp) {
    perror(argv[1]);
    return 2;
  }
  long total = strtol(argv[2], NULL, 10);
  long idx, a, v;
  int op;
  int have = fscanf(fp, "%ld %d %ld %ld", &idx, &op, &a, &v) == 4;
  for (long i = 0; i < total; i++) {
    while (have && idx == i) {
      psg_packet_t pkt;
      memset(&pkt, 0, sizeof(pkt));
      if (op == 0) {
        reset_psg();
      } else if (op == 1) {
        pkt.op = PSG_PKT_REG_WRITE;
        pkt.reg = (uint8_t)a;
        pkt.val = (uint8_t)v;
        PSG_process_packet(&pkt);
      } else if (op == 2) {
        pkt.op = PSG_PKT_CH_MUTE;
        pkt.reg = (uint8_t)a;
        pkt.val = (uint8_t)v;
        PSG_process_packet(&pkt);
      }
      have = fscanf(fp, "%ld %d %ld %ld", &idx, &op, &a, &v) == 4;
    }
    uint32_t d;
    PSG_render_block(&d, 1);
    printf("%u %u\n", d >> 16, d & 0xFFFF);
  }
  fclose(fp);
  return 0;
}
