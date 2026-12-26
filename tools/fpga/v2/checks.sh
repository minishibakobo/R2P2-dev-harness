#!/bin/sh
# main へ入れる前の検査一式を、2 つの列に分けて順に回す (skill r2p2-run)。log は tools/common/run_log.sh が tmp/work/runs/ に残す
#   sh tools/fpga/v2/checks.sh a   sys、picoruby:check、core_accept (約 25 分)。vendor/ に patch を当てる物は、取り合わないように全部こちら
#   sh tools/fpga/v2/checks.sh b   合成、firmware_test、core_test、ref_test (約 4 分)
# a と b は同時に回してよい。落ちた物があっても最後まで回り、1 つでも落ちれば 1 で終わる
cd "$(dirname "$0")/../../.." || exit 2
L=tools/common/run_log.sh
bad=0
run() { sh "$L" "$@" || bad=1; }
case $1 in
a)
  run sys bundle exec rake fpga:v2:sys
  run picoruby_check bundle exec rake picoruby:check
  run core_accept bundle exec rake fpga:v2:core_accept ;;
b)
  run synth bundle exec rake "fpga:synth[rite_v2_sys]"
  run firmware_test bundle exec ruby tools/fpga/v2/firmware_test.rb
  run core_test bundle exec ruby tools/fpga/v2/core_test.rb
  run ref_test bundle exec ruby tools/fpga/v2/ref_test.rb ;;
*) sed -n '2,5p' "$0"; exit 2 ;;
esac
echo "checks $1 done, bad=$bad"
exit $bad
