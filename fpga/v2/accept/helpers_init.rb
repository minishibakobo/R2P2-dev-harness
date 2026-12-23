# accept の参照が一番先に走らせるプログラム: helpers.rb の def を、mruby の test の C の init と同じクラスと名前に置く
# (mrb_init_test_env、mrb_init_test_iv、mrb_init_test_notimplement、mrb_init_test_sysfail、mrb_init_test_vformat、mrb_mruby_task_gem_test)。
# host では C の init (fpga/v2/accept/host_gem) が同じことをする
{ "__env_svar?": :__accept_env_svar_p, __env_len: :__accept_env_len, __env_svar_slot: :__accept_env_svar_slot,
  __env_svar_read: :__accept_env_svar_read, __env_svar_write: :__accept_env_svar_write, __env_cfunc_proc: :__accept_env_cfunc_proc_new,
  __env_shutdown_svar: :__accept_env_shutdown_svar, __iv_set_hidden: :__accept_iv_set_hidden }.each { |k, v| __accept_define_method(Object, k, v) }

class TestNotImplement; end
__accept_define_method(TestNotImplement, :gone, :__fpga_notimplement_m)
__accept_define_class_method(TestNotImplement, :gone, :__fpga_notimplement_m)
# 名前の無いフレーム (プログラムの一番外) から mrb_notimplement を呼んだ結果
begin
  __fpga_notimplement
  TestNotImplement::NAMELESS_RAISED = false
rescue NotImplementedError => e
  TestNotImplement::NAMELESS_RAISED = true
  TestNotImplement::NAMELESS_RESULT = e
end

# fail は、SystemCallError のある build (host も) では assert が呼ばずに飛ばすので、写していない
class TestSysFail
  SYSTEM_CALL_ERROR_DEFINED = Object.const_defined?(:SystemCallError)
end

module TestVFormat; end
{ z: :__accept_vf_0, c: :__accept_vf_c, d: :__accept_vf_i, f: :__accept_vf_v, i: :__accept_vf_i, l: :__accept_vf_l, n: :__accept_vf_v,
  s: :__accept_vf_s, C: :__accept_vf_v, v: :__accept_vf_v }.each { |k, v| __accept_define_class_method(TestVFormat, k, v) }

module TaskTest; end
%i[block block_then_raise install_probe_hook probe_count install_wake_hook clear_hook run_once reinit_context yield_from_c set_svar run_sync rerun suspending_proc]
  .each { |k| __accept_define_class_method(TaskTest, k, :"__accept_tasktest_#{k}") }
