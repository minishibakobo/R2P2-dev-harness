#include <mruby.h>
#include <stdio.h>
#include <stdint.h>

#define LCD_COLS 20
#define LCD_ROWS 9

uint32_t fpga_board_ms(void);
int fpga_board_logging(void);
void fpga_board_stim_sync(void);

static mrb_value
mrb_s_put(mrb_state *mrb, mrb_value klass)
{
  mrb_int x, y, c;
  mrb_get_args(mrb, "iii", &x, &y, &c);
  fpga_board_stim_sync();
  if (x < 0 || x >= LCD_COLS || y < 0 || y >= LCD_ROWS) return mrb_nil_value();
  if (fpga_board_logging()) {
    fprintf(stderr, "lcd %u %d %d %u\n", (unsigned)fpga_board_ms(), (int)x, (int)y, (unsigned)(c & 0xff));
  }
  return mrb_nil_value();
}

void
mrb_picoruby_lcd_gem_init(mrb_state *mrb)
{
  struct RClass *class_LCD = mrb_define_class(mrb, "LCD", mrb->object_class);
  mrb_define_class_method(mrb, class_LCD, "put", mrb_s_put, MRB_ARGS_REQ(3));
}

void
mrb_picoruby_lcd_gem_final(mrb_state *mrb)
{
}
