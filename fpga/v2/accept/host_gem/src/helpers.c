/*
** The C helpers of mruby's own test suite, for the host VM the acceptance
** run takes its expected results from (docs/fpga-v2-accept-method.md).
**
** mruby links these files into mrbtest only. They are read here unchanged;
** what differs is the clock below.
*/
#include <time.h>
#include <string.h>
#include <mruby.h>
#include <mruby/class.h>
#include <mruby/string.h>
#include "task_hal.h"

/* tasktest.c burns CPU until clock() has moved on, for the ticks to end the
   running task's timeslice meanwhile. The board model has no timer
   (firmware-patches/posix-board-clock.patch): time moves with bytecode and in
   the HAL's sleep. So each look at the clock lets one tick pass. */
static mrb_state *helpers_mrb;
static clock_t helpers_now;

static clock_t
helpers_clock(void)
{
  mrb_hal_task_sleep_us(helpers_mrb, MRB_TICK_UNIT * 1000);
  helpers_now += (clock_t)((double)MRB_TICK_UNIT / 1000.0 * (double)CLOCKS_PER_SEC);
  return helpers_now;
}
#define clock() helpers_clock()
#include "tasktest.c"
#undef clock

#include "env.c"
#include "notimplement.c"
#include "sysfail.c"
#include "vformat.c"
#include "iv.c"
#include "gc.c"
#include "ary_shared.c"

/* mrbgems/mruby-test/driver.c mrbtest_nofree_cstr (that file holds main) */
static mrb_value
mrbtest_nofree_cstr(mrb_state *mrb, mrb_value self)
{
  mrb_int len = RSTRING_EMBED_LEN_MAX + 1;
  char *buf = (char*)mrb_malloc(mrb, (size_t)len);
  memset(buf, 'x', (size_t)len);

  mrb_value str = mrb_str_new_static(mrb, buf, len);
  const char *cstr = RSTRING_CSTR(mrb, str);
  mrb_bool valid = cstr != buf &&
    memcmp(cstr, buf, (size_t)len) == 0 && cstr[len] == '\0';
  mrb_free(mrb, buf);
  return mrb_bool_value(valid);
}

void
mrb_fpga_accept_helpers_gem_init(mrb_state *mrb)
{
  helpers_mrb = mrb;
  mrb_define_module_function(mrb, mrb_define_module(mrb, "Mrbtest"), "nofree_cstr?", mrbtest_nofree_cstr, MRB_ARGS_NONE());
  mrb_init_test_vformat(mrb);
  mrb_init_test_notimplement(mrb);
  mrb_init_test_sysfail(mrb);
  mrb_init_test_env(mrb);
  mrb_init_test_iv(mrb);
  mrb_init_test_gc(mrb);
  mrb_init_test_ary_shared(mrb);
  mrb_mruby_task_gem_test(mrb);
}

void
mrb_fpga_accept_helpers_gem_final(mrb_state *mrb)
{
}
