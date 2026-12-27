# firmware のメソッド (fpga/firmware/*.rb の def、mruby ソースコード) を、C の関数にする (Ruby コード)。
#
# - **できる所だけ**を変える。変えられない所 (例外、確保、user の Ruby の呼び出し、整数でない演算、桁あふれ) に来たら 0 を返して降り、
#   VM がいつものバイトコードを初めから走らせる。だから降りる所より前に記憶へ書いてはいけない: 書いた後に降り得る関数は Unfit で断る
# - 書いた後の「型が違う」「64 bit をあふれる」は、番地と数だけを扱う関数では起こらないはずの事なので、黙って進まずに VM を止める (LOST)
# - 意味は firmware のまま。値は {tag, 64 bit} の組で、整数の + - * < などは tag が整数の時だけ
# - 確保する関数 (SURE) は、途中で GC も例外も起きないと入口で確かめてから始める (空き枠、GC の番、大きな空き記憶)。確かめられなければ初めからバイトコード
# - 中で呼ぶ firmware の関数 (__fpga_*) も同じように C にする。自分を呼ぶ関数は、降りない物だけ
require "prism"
require_relative "../fpga/v2/image"

module VmGen
  class Nruby
    class Unfit < StandardError; end
    AFTER = "may give up after a store"
    L = FpgaV2::Layout
    FIRMWARE = File.expand_path("../../fpga/firmware/*.rb", __dir__)
    CLASS_AT = { "Array" => :array_class, "String" => :string_class, "Hash" => :hash_class, "Range" => :range_class, "Integer" => :integer_class, "NilClass" => :nil_class, "Object" => :object_class, "Float" => :float_class, "Symbol" => :symbol_class, "Class" => :class_class, "Kernel" => :kernel_module }.freeze # 像の見出しの欄
    # C にするメソッド。よく呼ばれる物から足す (答えは変わらないので、足し引きは速さだけの事)
    METHODS = %w[Array#[] Array#[]= Array#size Array#empty? Integer#>> Integer#<< Integer#& Integer#| Integer#^ Integer#== Integer#<=> Integer#~ Integer#%
                 String#size String#empty? Hash#size Hash#empty? NilClass#nil? Object#nil?].freeze
    # 呼び出しの命令の中に開く物 (c.rb の site)。記憶に書かない関数だけ。引数の数 → メソッド
    INLINE = { 0 => "Array#size", 1 => "Array#[]" }.freeze
    # firmware の中の関数 (確保、GC)
    HELPERS = %w[__fpga_incremental_sweep_phase __fpga_obj_free __fpga_gc_mark __fpga_gc_mark_children __fpga_gc_mark_mt __fpga_gc_mark_tbl __fpga_add_gray_list
                 __fpga_incremental_marking_phase __fpga_gc_mark_value __fpga_gc_mark_values __fpga_mark_context_stack __fpga_mark_context
                 __fpga_ary_push __fpga_ary_expand_capa __fpga_ary_check_too_big __fpga_aref __fpga_check_frozen __fpga_est_malloc __fpga_est_free __fpga_est_realloc
                 __fpga_picorb_heap_malloc __fpga_picorb_heap_free __fpga_basic_alloc_func __fpga_free __fpga_lvspace_irep
                 __fpga_incremental_gc_phase __fpga_run_incremental __fpga_gc_drive __fpga_root_scan_phase __fpga_final_marking_phase __fpga_task_mark_all
                 __fpga_mark_gc_roots __fpga_prepare_incremental_sweep __fpga_gc_credit __fpga_incremental_gc_run __fpga_write_barrier __fpga_field_write_barrier].freeze
    # 数えて、よく走っていた物 (natives.rb が選ぶ)。1 行に 1 つ
    COUNTED = File.readlines(File.join(__dir__, "natives.txt"), chomp: true).reject { |l| l.empty? || l.start_with?("#") }.freeze
    # 小数の計算は、CPU の小数の命令でする (同じ IEEE 754 の double、最近接の丸め)。答えが NaN の時だけ、中身の決まりのある firmware の計算へ
    REAL = { "__fpga_f64_add" => "x + y", "__fpga_f64_sub" => "x - y", "__fpga_f64_mul" => "x * y", "__fpga_f64_div" => "x / y" }.freeze
    # 罠で呼ばれる関数 (命令の遅い道)。__fpga_reg / __fpga_setreg は罠を起こした枠のレジスタ
    TRAPS = %w[__fpga_op_enter_kw __fpga_op_STRING __fpga_op_SETIV __fpga_op_GETIDX __fpga_op_SETIDX __fpga_op_ARYCAT __fpga_op_BLOCK].freeze
    # 罠を起こした枠を見る primitive。C にできるのは、罠から来た関数の中だけ
    TRAPPED = %i[__fpga_ci __fpga_irep __fpga_reg __fpga_setreg].freeze
    # 途中で GC も例外も起きないと、入口の条件で確かめてから始める物。A(k) は k 番目の引数の値、T(k) は tag (0 は受け手)。
    # quiet(M, 枠の数, バイト): それだけ確保しても、GC が始まらず、足りなくもならない
    ARRAY_OK = ->(k, more) { "T(#{k}) == 7 && (LD32C(A(#{k}) + #{L::H_FLAGS}) & 255) == #{L::TT[:ARRAY]} && LD32C(A(#{k}) + #{L::A_LEN}) + #{more} <= 400" }
    # 短い文字列、ハッシュ、比べるのに user の Ruby を呼ばない鍵 (nil、真偽、整数、シンボル、小数、文字列)。t と p は C の式
    STRING_OK = ->(t, p) { "(#{t} == 7 && (LD32C(#{p} + #{L::H_FLAGS}) & 255) == #{L::TT[:STRING]} && LD32C(#{p} + #{L::S_LEN}) <= 4096)" }
    HASH_OK = ->(t, p) { "(#{t} == 7 && (LD32C(#{p} + #{L::H_FLAGS}) & 255) == #{L::TT[:HASH]})" }
    SURE = {
      "Integer#to_s" => "n == 0 && A(0) != 0 && quiet(M, 3, 16384)",
      "String#+" => "#{STRING_OK["T(0)", "A(0)"]} && #{STRING_OK["T(1)", "A(1)"]} && quiet(M, 1, 16384)",
      "__fpga_str_new" => "A(2) <= 4096 && quiet(M, 1, 16384)",
      "__fpga_op_STRING" => "GETP(LD32C(LD32C(LD32C(vm->trap_ci + #{L::CI_PROC}) + #{L::P_BODY}) + #{L::I_POOL}) + 16 * A(2)) >> 32 <= 4096 && quiet(M, 1, 16384)",
      "__fpga_op_SETIDX" => "#{HASH_OK["RT(0)", "RV(0)"]} && !(LD32C(RV(0) + #{L::H_FLAGS}) & FROZEN) && LD32C(RV(0) + #{L::HS_SIZE}) <= 200 && (RT(1) <= 5 || #{STRING_OK["RT(1)", "RV(1)"]}) && quiet(M, 2, 32768)",
      "Array#push" => "#{ARRAY_OK[0, 'n']} && !(LD32C(A(0) + #{L::H_FLAGS}) & FROZEN) && quiet(M, 1, 16384)",
      "Array#__fpga_push1" => "#{ARRAY_OK[0, 1]} && quiet(M, 0, 16384)",
      "__fpga_ary_push" => "#{ARRAY_OK[1, 1]} && quiet(M, 0, 16384)",
      "__fpga_ary_splat" => "#{ARRAY_OK[1, 0]} && quiet(M, 1, 16384)",
      "__fpga_ary_expand_capa" => "A(2) <= 400 && quiet(M, 0, 16384)",
      "__fpga_realloc_simple" => "A(2) <= 8192 && quiet(M, 0, 8192)",
      "__fpga_realloc" => "A(2) <= 8192 && quiet(M, 0, 8192)",
      "__fpga_malloc" => "A(1) <= 8192 && quiet(M, 0, 8192)",
      "__fpga_malloc_simple" => "A(1) <= 8192 && quiet(M, 0, 8192)",
      "__fpga_slot" => "quiet(M, 1, 0)",
      # 1 つ目: new(*args, **kw, &blk) の形で、キーワードを渡されていない呼び出し。2 つ目: 必須の引数だけの def を、ちょうどの数と、空のキーワードで呼ぶ
      # (new が initialize を呼ぶ時)
      "__fpga_op_enter_kw" => "A(2) <= 14 && (LD32C(LD32C(vm->trap_ci + #{L::CI_PROC}) + #{L::P_FLAGS}) & #{L::PROC_STRICT}) && quiet(M, 6, 16384) && " \
                              "(((A(1) & ~(31ull << 18 | 1ull << 12 | 3)) == 0 && (A(1) >> 12 & 1) && A(2) >= (A(1) >> 18 & 31) && !(LD8C(vm->trap_ci + #{L::CI_N}) & #{L::CI_KW_BIT})) || " \
                              "((A(1) & ~(31ull << 18 | 1)) == 0 && A(2) == (A(1) >> 18 & 31) && (LD8C(vm->trap_ci + #{L::CI_N}) & #{L::CI_KW_BIT}) && GETT(vm->trap_base + 16 * (A(2) + 1)) == 7 && " \
                              "(LD32C(GETP(vm->trap_base + 16 * (A(2) + 1)) + #{L::H_FLAGS}) & 255) == #{L::TT[:HASH]} && !LD32C(GETP(vm->trap_base + 16 * (A(2) + 1)) + #{L::HS_SIZE})))",
      "__fpga_op_SETIV" => "GETT(vm->trap_base) == 7 && (LD32C(GETP(vm->trap_base) + #{L::H_FLAGS}) & (255 | FROZEN)) == #{L::TT[:OBJECT]} && " \
                           "(!LD32C(GETP(vm->trap_base) + #{L::O_IV}) || LD32C(LD32C(GETP(vm->trap_base) + #{L::O_IV}) + #{L::MT_CAPA}) <= 64) && quiet(M, 0, 16384)",
      "__fpga_instance_alloc" => "T(1) == 7 && (LD32C(A(1) + #{L::H_FLAGS}) & 255) == #{L::TT[:CLASS]} && (LD32C(A(1) + #{L::H_FLAGS}) >> #{L::H_FLAGS_SHIFT} & 31) == #{L::TT[:OBJECT]} && quiet(M, 1, 0)",
      "__fpga_env_new" => "quiet(M, 1, 8192)",
      "__fpga_env_unshare" => "quiet(M, 0, 8192)",
      "__fpga_op_ARYCAT" => "(RT(0) == 0 || (RT(0) == 7 && (LD32C(RV(0) + #{L::H_FLAGS}) & 255) == #{L::TT[:ARRAY]} && LD32C(RV(0) + #{L::A_LEN}) <= 200)) && " \
                            "RT(1) == 7 && (LD32C(RV(1) + #{L::H_FLAGS}) & 255) == #{L::TT[:ARRAY]} && LD32C(RV(1) + #{L::A_LEN}) <= 200 && quiet(M, 1, 16384)",
      # Proc と env。特別な変数 ($~ など) を使う program では、枠ごとの表を先に作る事があるので降りる
      "__fpga_op_BLOCK" => "!LD32C(#{L::IMG.fetch(:svar_used) * 4}) && quiet(M, 2, 0)"
    }.freeze
    # SURE の中では起きない事。C にせず、来たら降りる (書いた後なら止まる)
    NEVER = %w[__fpga_full_gc __fpga_incremental_gc __fpga_incremental_gc_finish __fpga_raise_nomemory __fpga_raise __fpga_raisef __fpga_exc_raise __fpga_obj_alloc_core].freeze
    # めったに通らず、書いた後に降り得る関数。呼ぶ側のメソッドの入口 (GUARDS) で、そこを通らないと確かめてから始める。
    # 見張りが漏らせば LOST で止まる (黙って違う事はしない)
    RARE = %w[__fpga_fiber_free].freeze # 終わっていない Fiber を GC が片付ける時 (env を切り離すのに確保する)
    GUARDS = {
      "__fpga_obj_free" => "(LD32C(GETP(v + 16) + #{L::H_FLAGS}) & 255) == #{L::TT[:FIBER]}",
      "__fpga_incremental_sweep_phase" => "dead_fiber(M, (int64_t)GETP(v + 16))",
      "__fpga_incremental_gc_phase" => "LD32C(#{L::IMG.fetch(:gc_state) * 4}) == 2 && dead_fiber(M, (int64_t)GETP(v + 16))",
      "__fpga_run_incremental" => "open_fiber(M)", "__fpga_gc_drive" => "open_fiber(M)", "__fpga_incremental_gc_run" => "open_fiber(M)"
    }.freeze
    DIV = { :/ => 1, :% => 2 }.freeze # vm_body.h の int_op の番号 (floor)
    BIN = { :+ => "add", :- => "sub", :* => "mul" }.freeze
    CMP = %i[< > <= >=].freeze
    BITS = { __fpga_and: "&", __fpga_or: "|", __fpga_xor: "^" }.freeze

    attr_reader :names

    def initialize
      @defs = {}
      Dir[FIRMWARE].sort.each { |f| scan(Prism.parse_file(f).value, nil) }
      @done = {}
      @unfit = {}
      @busy = []
      @code = {}
      @skipped = {}
      @alone = {} # メソッド → 入口の C の関数の名前
      wanted = (METHODS + COUNTED + SURE.keys.map { |k| k.start_with?("__fpga_") ? "Object##{k}" : k } + HELPERS.map { |h| "Object##{h}" } + TRAPS.map { |t| "Object##{t}" }).uniq
      @names = wanted.select do |m|
        name = m.sub(/\AObject#(?=__fpga_)/, "")
        next if !@defs.key?(name) || ENV["VMGEN_NO"].to_s.split(",").include?(name) # VMGEN_NO: 食い違いを追う時に外す
        @alone[m] = fn(name, {}, sure: SURE.key?(name), trap: TRAPS.include?(name))[:c]
      rescue Unfit => e
        @skipped[m] = e.message
        false
      end
    end
    attr_reader :skipped
    attr_accessor :herd # 群れ (flock_vm.rb)。表の最後に足す
    # [番号, C の関数の名前, 渡さない引数の数]
    def inline(argc)
      m = INLINE.fetch(argc)
      d = @done.fetch(m)
      raise "#{m} stores" if d[:stores]
      [@names.index(m) + 1, d[:c], d[:req] + d[:opt] - argc]
    end
    # C の側からじかに呼ぶ時の、関数の名前と、入口の条件
    def direct(m) = [@alone.fetch("Object##{m}"), SURE.fetch(m)]

    # バイトコードの番地 → C の関数の番号。像の中の番地は、同じ firmware なら変わらない。user が再定義したメソッドは別の番地なので、当たらない
    def ireps(ref)
      @names.each_with_index.to_h do |m, i|
        klass, name = m.split("#")
        c = ref.r32(L::IMG.fetch(CLASS_AT.fetch(klass)) * L::WORD)
        v = ref.method_in(c, ref.sym_id(name))
        raise "#{m} is not a method" if v == L::MT_REMOVED || v.zero?
        [ref.r32((v & ~7) + L::P_BODY), i + 1]
      end.merge(@herd ? @herd.ireps(ref, @names.size + 1) : {})
    end

    # C の関数の全部と、番号で呼ぶ表。番号 0 は無し
    def source
      table = @names.map do |m|
        c = @alone.fetch(m)
        m = m.sub(/\AObject#(?=__fpga_)/, "")
        req, opt = arity(@defs.fetch(m))
        [c, req, req + opt, GUARDS[m] || (SURE[m] && "!(#{SURE[m]})"), rest(@defs.fetch(m)), !m.start_with?("__fpga_")]
      end
      <<~C
        typedef struct { uint64_t p; uint32_t t; } val_t;
        #define V(tag, x) ((val_t){(uint64_t)(x), (tag)})
        #define INT(v, no) ({ const val_t v_ = (v); if (UNLIKELY(v_.t != 3)) no; (int64_t)v_.p; })
        #define ARITH(op, a, b, no) ({ int64_t r_; if (UNLIKELY(__builtin_##op##_overflow((int64_t)(a), (int64_t)(b), &r_))) no; r_; })
        // 書いた後に起こらないはずの事が起きた。やり直せないので止める
        #define LOST() do { fprintf(stderr, "%s: gave up after a store (line %d)\\n", __func__, __LINE__); abort(); } while (0)
        // 参照が積んでいるはずの firmware の枠の数 (VM_TRACE の時だけ)。GC が走っている context の枠の数を調べた量に足すので、検査では合わせる
        #ifdef VM_TRACE
        static int depth_;
        static void leave_(int *x) { (void)x; depth_--; }
        #define FRAME() __attribute__((cleanup(leave_))) int frame_ = depth_++; (void)frame_
        #define DEPTH(M, c) ((c).p == LD32C(#{L::IMG.fetch(:c) * 4}) ? depth_ : 0)
        // 名前のあるメソッドの枠を積む時、参照は余りが無ければ値と枠の並びを広げて引っ越す (ref.rb の extend_ctx)。枠を積まない C は引っ越さず、
        // 番地が合わなくなるので、検査ではその 1 回をバイトコードに任せる。64 は firmware のメソッドのレジスタの数より多い数
        #define ROOM() do { const uint32_t c_ = (uint32_t)LD32C(#{L::IMG.fetch(:c) * 4}); \\
            if (LD32C(c_ + #{L::CTX_CI}) + CI_SIZE * #{L::CI_RESERVE + 2} > LD32C(c_ + #{L::CTX_CIEND}) || v + 16 * #{L::STACK_RESERVE + 64} > LD32C(c_ + #{L::CTX_STEND})) return 0; } while (0)
        #else
        #define ROOM()
        #define FRAME()
        #define DEPTH(M, c) 0
        #endif
        // 終わっていない Fiber が、どこかにあるか (印付けから掃除までを続けてする時は、どれが死ぬかまだ分からない)
        static int open_fiber(uint64_t *M) {
          for (uint32_t page = (uint32_t)LD32C(#{L::IMG.fetch(:gc_heaps) * 4}); page; page = (uint32_t)LD32C(page + #{L::HP_NEXT}))
            for (uint32_t i = 0, p = page + #{L::HP_OBJECTS}; i < #{L::MRB_HEAP_PAGE_SIZE}; i++, p += #{L::SLOT})
              if ((LD32C(p + #{L::H_FLAGS}) & 255) == #{L::TT[:FIBER]}) {
                const uint32_t c = (uint32_t)LD32C(p + #{L::FB_CXT});
                if (c && LD32C(c + #{L::CTX_STATUS}) != #{L::FIBER_TERMINATED}) return 1;
              }
          return 0;
        }
        #define FROZEN #{L::H_FROZEN}u
        // def push(*vals) のように残りを受けるメソッドは、参照 (バイトコード) では引数の配列を作る。C にした版は、本家の C と同じく作らない。
        // 確保の数が違うと GC の時期がずれるので、突き合わせの時 (VM_TRACE) だけ、使わない配列を同じように作る
        #ifdef VM_TRACE
        #define REST_ARRAY() do { \
            if (n > #{L::A_EMBED}) return 0; \
            const uint32_t p_ = obj_alloc(M, #{L::TT[:ARRAY]}, (uint32_t)LD32C(LD32C(#{L::IMG.fetch(:core_classes) * 4}) + #{L::CORE_ARRAY * 4})); \
            if (!p_) return 0; \
            if (n) { ST32C(p_ + #{L::A_LEN}, n); ST32C(p_ + #{L::A_CAPA}, #{L::A_EMBED}); ST32C(p_ + #{L::A_PTR}, p_ + #{L::A_EMBED_AT}); } \
            for (uint32_t i_ = 0; i_ < n; i_++) PUTV(p_ + #{L::A_EMBED_AT} + 16 * i_, GETT(v + 16 + 16 * i_), GETP(v + 16 + 16 * i_)); \
          } while (0)
        // 作った後で降りると、2 度作ることになる
        #define REST_DONE(ok) ({ const int ok_ = (ok); if (!ok_) { fprintf(stderr, "%s: gave up after the rest array, n %u len %u capa %u\\n", __func__, n, (unsigned)LD32C(GETP(v) + #{L::A_LEN}), (unsigned)LD32C(GETP(v) + #{L::A_CAPA})); abort(); } ok_; })
        #else
        #define REST_ARRAY()
        #define REST_DONE(ok) (ok)
        #endif
        // 枠を slots 個、記憶を bytes まで確保しても、GC が始まらず、足りなくもならないか (答えが偽でも間違いではない)
        static int quiet(const uint64_t *M, uint32_t slots, uint32_t bytes) {
          if (LD32C(#{L::IMG.fetch(:gc_stress) * 4}) || LD32C(#{L::IMG.fetch(:gc_collecting) * 4})) return 0;
          if (slots) {
            const int64_t debt = (int64_t)(LD32C(#{L::IMG.fetch(:gc_debt) * 4}) << 32 | LD32C(#{L::IMG.fetch(:gc_debt_lo) * 4}));
            uint32_t page = (uint32_t)LD32C(#{L::IMG.fetch(:gc_free_heaps) * 4}), found = 0;
            for (; page && found < slots; page = (uint32_t)LD32C(page + #{L::HP_FREE_NEXT})) // 空き枠を slots 個まで数える
              for (uint32_t p = (uint32_t)LD32C(page + #{L::HP_FREELIST}); p && found < slots; p = (uint32_t)LD32C(p + #{L::FREE_NEXT})) found++;
            if (debt + slots > 0 || found < slots || LD32C(#{L::IMG.fetch(:gc_arena_idx) * 4}) + slots + 1 > LD32C(#{L::IMG.fetch(:gc_arena_capa) * 4})) return 0;
          }
          if (!bytes) return 1;
          const uint64_t limit = LD32C(#{L::IMG.fetch(:gc_malloc_threshold) * 4});
          if (limit && LD32C(#{L::IMG.fetch(:gc_malloc_increase) * 4}) + 2 * bytes >= limit) return 0;
          const uint32_t est = (uint32_t)LD32C(#{L::IMG.fetch(:est_heap) * 4});
          return est && (LD16C(est + #{L::MP_FLI_BITMAP}) & 64); // 一番大きい組 (64 KB 以上の空き) がある
        }
        // __fpga_obj_alloc の速い道 (tools/fpga/v2/ref.rb の obj_alloc_fast? と obj_alloc)。乗れなければ 0
        static uint32_t obj_alloc(uint64_t *M, uint32_t tt, uint32_t cls) {
          const int64_t debt = (int64_t)(LD32C(#{L::IMG.fetch(:gc_debt) * 4}) << 32 | LD32C(#{L::IMG.fetch(:gc_debt_lo) * 4})) + 1;
          const uint32_t page = (uint32_t)LD32C(#{L::IMG.fetch(:gc_free_heaps) * 4}), idx = (uint32_t)LD32C(#{L::IMG.fetch(:gc_arena_idx) * 4});
          if (LD32C(#{L::IMG.fetch(:gc_stress) * 4}) || debt > 0 || !page || idx + 2 > LD32C(#{L::IMG.fetch(:gc_arena_capa) * 4})) return 0;
          const uint32_t p = (uint32_t)LD32C(page + #{L::HP_FREELIST});
          ST32C(#{L::IMG.fetch(:gc_debt) * 4}, debt >> 32); ST32C(#{L::IMG.fetch(:gc_debt_lo) * 4}, debt);
          ST32C(page + #{L::HP_FREELIST}, LD32C(p + #{L::FREE_NEXT}));
          if (!LD32C(page + #{L::HP_FREELIST})) ST32C(#{L::IMG.fetch(:gc_free_heaps) * 4}, LD32C(page + #{L::HP_FREE_NEXT}));
          ST32C(#{L::IMG.fetch(:gc_live) * 4}, LD32C(#{L::IMG.fetch(:gc_live) * 4}) + 1);
          ST32C(LD32C(#{L::IMG.fetch(:gc_arena) * 4}) + idx * 4, p); ST32C(#{L::IMG.fetch(:gc_arena_idx) * 4}, idx + 1);
          for (uint32_t i = 0; i < #{L::SLOT}; i += 8) ST64C(p + i, 0);
          ST32C(p + #{L::H_CLASS}, cls); ST32C(p + #{L::H_FLAGS}, tt | LD32C(#{L::IMG.fetch(:gc_current_white_part) * 4}) << #{L::H_COLOR_SHIFT});
          return p;
        }
        static __attribute__((noinline)) void fill(uint64_t *M, uint32_t at, int byte, int64_t n) { for (int64_t i = 0; i < n; i++) ST8C(at + i, byte); }
        static __attribute__((noinline)) void copy(uint64_t *M, uint32_t to, uint32_t from, int64_t n) {
          if (to <= from) for (int64_t i = 0; i < n; i++) ST8C(to + i, LD8C(from + i)); else for (int64_t i = n; i-- > 0;) ST8C(to + i, LD8C(from + i));
        }
        static inline uint64_t shift(uint64_t x, int64_t n) { return n >= 0 ? (n > 63 ? 0 : x << n) : (n < -63 ? 0 : x >> -n); }
        #{@done.keys.map { |k| @code[k][0] }.join}#{@done.keys.map { |k| @code[k][1] }.join}
        // これから掃除する page に、死んだ Fiber があるか (__fpga_incremental_sweep_phase と同じ順に page をたどる)
        static int dead_fiber(uint64_t *M, int64_t limit) {
          const uint32_t prev = (uint32_t)LD32C(#{L::IMG.fetch(:gc_sweeps) * 4});
          const uint32_t other = ((uint32_t)LD32C(#{L::IMG.fetch(:gc_current_white_part) * 4}) << 8) ^ 768;
          uint32_t page = prev ? (uint32_t)LD32C(prev + #{L::HP_NEXT}) : (uint32_t)LD32C(#{L::IMG.fetch(:gc_heaps) * 4});
          for (int64_t tried = 0; page && tried < limit; tried += #{L::MRB_HEAP_PAGE_SIZE}, page = (uint32_t)LD32C(page + #{L::HP_NEXT}))
            for (uint32_t i = 0, p = page + #{L::HP_OBJECTS}; i < #{L::MRB_HEAP_PAGE_SIZE}; i++, p += #{L::SLOT}) {
              const uint32_t f = (uint32_t)LD32C(p + #{L::H_FLAGS});
              if ((f & 255) == #{L::TT[:FIBER]} && (f & other)) return 1;
            }
          return 0;
        }
                typedef int (*native_t)(vm_t *vm, uint64_t *M, uint32_t v, uint32_t n, val_t *out);
        #{table.each_with_index.map { |row, i| wrapper(*row, i + 1) }.join}#{@herd&.source}static const native_t NATIVE[] = {0, #{[*(1..table.size).map { |i| "native_#{i}" }, *(%w[herd_each herd_const_clear] if @herd)].join(', ')}};
        // 罠の番号 → C の関数の番号
        static inline uint32_t trap_native(uint32_t no) { switch (no) { #{TRAPS.filter_map { |t| (i = @names.index("Object##{t}")) && "case #{trap_no(t)}: return #{i + 1};" }.join(' ')} default: return 0; } }
      C
    end

    private

    def trap_no(name) = FpgaV2::Ops::NUM[name.delete_prefix("__fpga_op_")] || (FpgaV2::Ops::NAMES.size + FpgaV2::Image::HW_TRAPS.index(name))
    # 残り全部を受ける引数の名前 (*vals)
    def rest(node) = node.parameters&.rest&.name

    def scan(node, klass)
      case node
      when Prism::ClassNode, Prism::ModuleNode then klass = node.constant_path.slice
      when Prism::SingletonClassNode then return
      when Prism::DefNode
        return if node.receiver
        @defs["#{klass || 'Object'}##{node.name}"] = node
        @defs[node.name.to_s] = node if node.name.start_with?("__fpga_")
        return
      end
      node.compact_child_nodes.each { |c| scan(c, klass) }
    end

    def cname(m) = "n_#{m.gsub(/[^A-Za-z0-9_]/) { |c| format('_%02x', c.ord) }}"

    def arity(node)
      ps = node.parameters
      return [0, 0] unless ps
      raise Unfit, "parameters" if ps.posts.any? || ps.keywords.any? || ps.keyword_rest || ps.block
      [ps.requireds.size, ps.optionals.size]
    end

    # 引数は R[a+1] から。n は渡された数
    def wrapper(c, lo, hi, guard, rest, named, i)
      args = (0...hi).map { |k| k < lo ? "ARG(#{k + 1})" : "n > #{k} ? ARG(#{k + 1}) : V(15, 0)" }
      "static int native_#{i}(vm_t *vm, uint64_t *M, uint32_t v, uint32_t n, val_t *out) {\n" \
        "  if (n < #{lo}#{" || n > #{hi}" unless rest}) return 0;\n#{"  ROOM();\n" if named}#define A(k) (GETP(v + 16 * (k)))\n#define T(k) (GETT(v + 16 * (k)))\n#define RV(k) (GETP(vm->trap_base + (uint32_t)(A(1) + (k)) * 16))\n#define RT(k) (GETT(vm->trap_base + (uint32_t)(A(1) + (k)) * 16))\n#{"  if (#{guard}) return 0;\n" if guard}#undef A\n#undef T\n#undef RV\n#undef RT\n#define ARG(k) V(GETT(v + 16 * (k)), GETP(v + 16 * (k)))\n#{"  REST_ARRAY();\n" if rest}  return #{"REST_DONE" if rest}(#{c}(vm, M, ARG(0)#{args.map { |a| ", #{a}" }.join}#{", v, n" if rest}, out));\n#undef ARG\n}\n"
    end

    # 関数 1 つ。中で呼ぶ物を先に出す。答えは {stores: 記憶に書くか, gives: 降り得るか, req:, opt:}
    # known: 呼ぶ所で値の決まっている引数 (true、false、nil)。通らない道は出さない
    # sure: 途中で GC も例外も起きないと確かめてから呼ぶ版 (SURE)
    # trap: 罠から来た関数の中 (TRAPPED が使える)
    def fn(m, known = {}, sure: false, trap: false)
      node = @defs.fetch(m)
      base = m
      m = [m, *known.map { |k, v| "#{k}_#{v.inspect}" }, *("sure" if sure), *("trap" if trap)].join("__")
      return @done.fetch(m) if @done.key?(m)
      raise Unfit, @unfit[m] if @unfit.key?(m)
      # 自分を呼んでいる途中: 書く、降りない、と仮に決め、できた後で確かめる
      return { stores: true, gives: false, req: arity(node)[0], opt: arity(node)[1], c: cname(m) }.tap { (@again ||= {})[m] = true } if @busy.include?(m)

      @busy << m
      before = @done.keys
      saved = [@body, @vars, @tmp, @dirty, @stores, @gives, @after, @known, @left, @sure, @rest, @trap, @ways]
      @sure = sure
      @trap = trap
      @rest = rest(node)
      @left = false
      req, opt = arity(node)
      @known = known
      @body = []
      @vars = {}
      @after = []
      @tmp = 0
      @ways = 0 # 今いる分かれ道の深さ
      @dirty = @stores = @gives = false
      params = (node.parameters&.requireds || []).map(&:name) + (node.parameters&.optionals || []).map(&:name)
      params.each { |p| @vars[p] = true }
      put("vm->consts++;") if base == "__fpga_const_cache_clear" # flock_vm.rb が定数の値を覚えている
      (node.parameters&.optionals || []).each { |o| put("if (l_#{o.name}.t == 15) {"); put("l_#{o.name} = #{val(o.value)}; }") }
      if REAL.key?(base)
        # 参照は途中で使い捨ての配列を作るので、突き合わせの時 (VM_TRACE) は firmware の計算のまま
        put("#ifndef VM_TRACE\n  { double x, y, z; memcpy(&x, &l_a.p, 8); memcpy(&y, &l_b.p, 8); z = #{REAL[base]}; if (z == z) { uint64_t q; memcpy(&q, &z, 8); *out = V(3, q); return 1; } }\n#endif")
      end
      last = node.body ? val(node.body) : "V(0, 0)"
      put("*out = #{last}; return 1;")
      raise Unfit, "calls itself and may give up" if @again&.key?(m) && @gives
      locals = (@vars.keys - params).map { |v| " val_t l_#{v} = V(0, 0);" }.join
      head = "static #{'inline __attribute__((always_inline)) ' if INLINE.value?(m)}int #{cname(m)}(vm_t *vm, uint64_t *M, val_t self#{params.map { |p| ", val_t l_#{p}" }.join}#{', uint32_t rest_, uint32_t n_' if @rest}, val_t *out)"
      frame = FpgaV2::Image::PRIMS.include?(base) ? "" : " FRAME();" # マイクロ命令の手順になった関数は、参照でも枠を積まない
      @body.map! { |l| l.sub(/INT\(V\(3, ARITH\(add, (\w+), INT64_C\(1\), LOST\(\)\)\), LOST\(\)\)/) { "INT(V(3, ARITH(add, #{$1} + DEPTH(M, l_c), INT64_C(1), LOST())), LOST())" } } if m == "__fpga_gc_mark_children" # children += (ci - cibase) / 64 + 1 の所だけ
      @code[m] = ["#{head};\n", "#{head} {#{frame}#{locals}\n  #{@body.join("\n  ")}\n}\n"]
      @done[m] = { stores: @stores, gives: @gives, req: req, opt: opt, c: cname(m) }
    rescue Unfit => e
      @unfit[m] = e.message
      # できると仮に決めて先に作った物は、作り直す (次に要る時)
      (@done.keys - before).each { |k| @done.delete(k) } if before && (@again&.delete(m))
      raise
    ensure
      if saved
        @busy.delete(m)
        @body, @vars, @tmp, @dirty, @stores, @gives, @after, @known, @left, @sure, @rest, @trap, @ways = saved
      end
    end

    # ここで続けられない時の C: まだ書いていなければ降りる
    def no = @dirty ? "LOST()" : "return 0"

    def put(s) = @body << s
    def tmp = "t#{@tmp += 1}"

    # ここから先は C にできない (例外、user の Ruby の呼び出しなど、本当に通り得る道)。もう書いていたら、やり直せないので断る
    def give_up(why)
      raise Unfit, "#{AFTER} (#{why})" if @dirty && !@sure
      if @dirty
        put("LOST(); /* #{why} */")
        return "V(0, 0)"
      end
      @gives = true
      put("return 0; /* #{why} */")
      "V(0, 0)"
    end

    def int(node)
      return "INT64_C(#{node.value})" if node.is_a?(Prism::IntegerNode)
      e = val(node)
      "INT(#{e}, #{no})"
    end

    # primitive の引数は、tag を見ずに 64 bit をそのまま使う
    def raw(node) = "(#{val(node)}).p"

    # 作る時に決まる真偽 (決まらなければ nil)
    def fixed(node)
      case node
      when Prism::TrueNode then true
      when Prism::FalseNode then false
      when Prism::LocalVariableReadNode then @known[node.name]
      when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1 ? fixed(node.body.body[0]) : nil
      when Prism::AndNode then [fixed(node.left), fixed(node.right)].then { |a, b| a == false || b == false ? false : a && b }
      when Prism::OrNode then [fixed(node.left), fixed(node.right)].then { |a, b| a || b ? true : (a == false && b == false ? false : nil) }
      when Prism::CallNode
        return unless node.name == :== && node.receiver
        a, b = fixed(node.receiver), fixed(node.arguments.arguments[0])
        a.nil? || b.nil? ? nil : a == b
      end
    end

    # 真か (C の int)
    def truth(node)
      case node
      when Prism::ParenthesesNode then return truth(node.body.body[0]) if node.body&.body&.size == 1
      when Prism::AndNode, Prism::OrNode
        t = tmp
        put("int #{t} = #{truth(node.left)};")
        put("if (#{'!' if node.is_a?(Prism::OrNode)}#{t}) {")
        branch { put("#{t} = #{truth(node.right)}; }") }
        merge(1)
        return t
      when Prism::CallNode
        return "!(#{truth(node.receiver)})" if node.name == :! && node.receiver
        if CMP.include?(node.name)
          a = hold("int64_t", int(node.receiver))
          return "(#{a} #{node.name} #{int(node.arguments.arguments[0])})"
        end
        return same(node) if %i[== !=].include?(node.name) && node.receiver
      end
      t = hold("val_t", val(node))
      "(#{t}.t != 0 && #{t}.t != 1)"
    end

    # == と !=: 整数、nil、true、false、シンボル、undef どうしだけ (物と小数は降りる)
    def same(node)
      a = hold("val_t", val(node.receiver))
      b = hold("val_t", val(node.arguments.arguments[0]))
      put("if (#{a}.t == 5 || #{a}.t == 7 || #{b}.t == 5) #{no};")
      "(#{'!' if node.name == :!=}(#{a}.t == #{b}.t && #{a}.p == #{b}.p))"
    end

    def hold(type, e) = tmp.tap { |t| put("const #{type} #{t} = #{e};") }

    # 分かれ道の中。書いたかどうかは、どれかの道で書いていれば書いた事にする。必ず戻る道 (@left) の書きは、後に関わらない
    def branch
      before = @dirty
      left = @left
      @left = false
      @ways += 1
      r = yield
      @ways -= 1
      @after << [@dirty && !@left, @left]
      @dirty = before
      @left = left
      r
    end

    # 道は count 本。1 本なら、通らない道がもう 1 つある
    def merge(count)
      ways = @after.pop(count)
      @dirty |= ways.any?(&:first)
      @left = true if count > 1 && ways.all?(&:last)
    end

    def statements(node)
      v = "V(0, 0)"
      safe = nil # まだ書いていない、一番後ろの文の頭
      node.body.each_with_index do |n, i|
        put("(void)(#{v});") if i.positive?
        safe = [@body.size, @stores, @after.size, @ways] unless @dirty
        v = val(n)
        break if @left # 後ろは通らない
      end
      v
    rescue Unfit => e
      # 書いた後に降り得る道: 書く前の文まで戻して、そこで降りる (その道は全部バイトコードになる)。ほかに C で終わる道が無ければ無駄なので、断る
      raise unless safe && e.message.start_with?(AFTER) && (safe[3].positive? || @body.first(safe[0]).any? { |l| l.include?("return 1;") })
      @body.slice!(safe[0]..)
      @stores = safe[1]
      @after.slice!(safe[2]..)
      @ways = safe[3]
      @dirty = false
      give_up(e.message)
      @left = true
      "V(0, 0)"
    end

    def val(node)
      case node
      when nil, Prism::NilNode then "V(0, 0)"
      when Prism::TrueNode then "V(2, 0)"
      when Prism::FalseNode then "V(1, 0)"
      when Prism::SelfNode then "self"
      when Prism::IntegerNode then node.value.bit_length < 64 ? "V(3, INT64_C(#{node.value}))" : give_up("a big literal")
      when Prism::LocalVariableReadNode then node.name == @rest ? give_up("the rest array") : "l_#{node.name}"
      when Prism::LocalVariableWriteNode then assign(node.name, val(node.value))
      when Prism::LocalVariableOperatorWriteNode then assign(node.name, "V(3, #{arith(node.binary_operator, "INT(l_#{node.name}, #{no})", node.value)})")
      when Prism::ParenthesesNode then val(node.body)
      when Prism::StatementsNode then statements(node)
      when Prism::ReturnNode
        put("*out = #{val(node.arguments&.arguments&.first)}; return 1;")
        @left = true
        "V(0, 0)"
      when Prism::IfNode, Prism::UnlessNode then choose(node)
      when Prism::ElseNode then val(node.statements)
      when Prism::WhileNode, Prism::UntilNode then loop_of(node)
      when Prism::NextNode
        return give_up("next with a value") if node.arguments
        put("continue;")
        "V(0, 0)"
      when Prism::BreakNode
        return give_up("break with a value") if node.arguments
        put("break;")
        "V(0, 0)"
      when Prism::AndNode, Prism::OrNode
        t = tmp
        put("val_t #{t} = #{val(node.left)};")
        put("if (#{t}.t #{node.is_a?(Prism::AndNode) ? '> 1' : '<= 1'}) {")
        branch { put("#{t} = #{val(node.right)}; }") }
        merge(1)
        t
      # シンボルの番号とクラスの番地は、起動の直後の物で決まっている
      when Prism::SymbolNode then "V(4, #{booted.sym_id(node.unescaped)})"
      when Prism::ConstantReadNode then constant(node.name.to_s) || give_up("the constant #{node.name}")
      when Prism::ArrayNode then array(node)
      when Prism::CallNode then call(node)
      else give_up(node.class.name.split("::").last)
      end
    end

    def booted = @booted ||= FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP)

    # 組み込みのクラスだけ
    def constant(name)
      row = booted.iv_row(booted.r32(L::IMG.fetch(:object_class) * L::WORD), booted.sym_id(name))
      return if row.zero? || booted.r8(row + L::IV_VAL + 3) != L::TAG_OBJ
      c = booted.r32(row + L::IV_VAL + 12)
      "V(7, #{c})" if [L::TT[:CLASS], L::TT[:MODULE]].include?(booted.tt_of(c))
    end

    def assign(name, e)
      raise Unfit, "#{name} is assigned" if @known.key?(name)
      @vars[name] = true
      put("l_#{name} = #{e};")
      "l_#{name}"
    end

    def choose(node)
      unless (go = fixed(node.predicate)).nil?
        go = !go if node.is_a?(Prism::UnlessNode)
        return val(go ? node.statements : (node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause))
      end
      t = tmp
      c = truth(node.predicate)
      put("val_t #{t} = V(0, 0);")
      put("if (#{'!' if node.is_a?(Prism::UnlessNode)}(#{c})) {")
      branch { put("#{t} = #{val(node.statements)};") }
      put("} else {")
      other = node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause
      branch { put("#{t} = #{val(other)}; }") }
      merge(2)
      t
    end

    def loop_of(node)
      raise Unfit, "begin ... end while" if node.begin_modifier?
      # 中で書くなら、2 周目は書いた後: 初めから書いた後として作り直す
      at = @body.size
      kept = [@tmp, @dirty, @stores]
      @stores = false
      rounds(node)
      if @stores && !kept[1]
        @body.slice!(at..)
        @tmp = kept[0]
        @dirty = true
        rounds(node)
      end
      @stores ||= kept[2]
      "V(0, 0)"
    end

    def rounds(node)
      put("for (;;) {")
      put("if (#{'!' if node.is_a?(Prism::WhileNode)}(#{truth(node.predicate)})) break;")
      left = @left
      put("(void)(#{val(node.statements)}); }")
      @left = left
    end

    def arith(op, a, node)
      return give_up("operator #{op}") && "0" unless BIN.key?(op) || DIV.key?(op)
      a = hold("int64_t", a)
      b = int(node)
      return "({ uint64_t q_; if (UNLIKELY(int_op(#{DIV[op]}, (uint64_t)#{a}, (uint64_t)#{b}, &q_))) #{no}; (int64_t)q_; })" if DIV.key?(op)
      "ARITH(#{BIN[op]}, #{a}, #{b}, #{no})"
    end

    def call(node)
      args = node.arguments&.arguments || []
      name = node.name
      return give_up("a block") if node.block || args.any? { |a| a.is_a?(Prism::SplatNode) || a.is_a?(Prism::KeywordHashNode) }
      return prim(name, args) if node.receiver.nil? && name.start_with?("__fpga_")
      return give_up("a call of #{name}") unless node.receiver
      return helper("Array##{name}", args, hold("val_t", val(node.receiver))) if @defs.key?("Array##{name}") && name.start_with?("__fpga_")

      case name
      when :!, :<, :>, :<=, :>=, :==, :!= then "V((#{truth(node)}) ? 2 : 1, 0)"
      when :+, :-, :*, :/, :% then "V(3, #{arith(name, int(node.receiver), args[0])})"
      when :-@ then "V(3, #{arith(:-, '0', node.receiver)})"
      when :nil? then "V((#{val(node.receiver)}).t == 0 ? 2 : 1, 0)"
      else give_up("a call of #{name}")
      end
    end

    # 要素が 2 つまでの配列 (枠の中に収まる)
    def array(node)
      return give_up("an array") unless @sure # 確保は、入口で確かめた版だけ
      return give_up("a long array") if node.elements.size > L::A_EMBED || node.elements.any?(Prism::SplatNode)
      vs = node.elements.map { |e| hold("val_t", val(e)) }
      p = hold("uint32_t", "obj_alloc(M, #{L::TT[:ARRAY]}, (uint32_t)LD32C(LD32C(#{L::IMG.fetch(:core_classes) * 4}) + #{L::CORE_ARRAY * 4}))")
      put("if (!#{p}) #{no};")
      @gives ||= !@dirty
      @dirty = @stores = true
      unless vs.empty?
        put("ST32C(#{p} + #{L::A_LEN}, #{vs.size}); ST32C(#{p} + #{L::A_CAPA}, #{L::A_EMBED}); ST32C(#{p} + #{L::A_PTR}, #{p} + #{L::A_EMBED_AT});")
        vs.each_with_index { |v, i| put("PUTV(#{p} + #{L::A_EMBED_AT + i * L::VALUE}, #{v}.t, #{v}.p);") }
      end
      "V(7, #{p})"
    end

    def prim(name, args)
      return give_up(name) if name == :__fpga_obj_alloc && !@sure || TRAPPED.include?(name) && !@trap
      # *vals は配列を作らず、渡されたレジスタを直に見る。ほかの使い方は降りる
      if @rest && args[0].is_a?(Prism::LocalVariableReadNode) && args[0].name == @rest
        return "V(3, n_)" if name == :__fpga_alen
        if name == :__fpga_check_argc # 数が合わなければ降りて、例外はバイトコードが上げる
          max = int(args[2])
          put("if ((int64_t)n_ < #{int(args[1])} || (#{max} >= 0 && (int64_t)n_ > #{max})) #{no};")
          @gives ||= !@dirty
          return "V(0, 0)"
        end
        return give_up("the rest array") unless name == :__fpga_aref
        at = hold("uint32_t", "rest_ + 16 + 16 * (uint32_t)#{int(args[1])}")
        return "V(GETT(#{at}), GETP(#{at}))"
      end
      # setreg の 2 つ目は tag も要るので、下で 1 度だけ計算する (引数の中で確保することがある)
      a = (name == :__fpga_setreg ? args.first(1) : args).map { |x| hold("uint64_t", raw(x)) } if %i[__fpga_ld8 __fpga_ld32 __fpga_ldv __fpga_addr __fpga_int __fpga_obj __fpga_mkval __fpga_hi __fpga_lo __fpga_image __fpga_shl __fpga_shr
                                                          __fpga_st8 __fpga_st32 __fpga_clz __fpga_fill __fpga_copy __fpga_rem __fpga_core __fpga_reg __fpga_setreg __fpga_obj_alloc].include?(name) || BITS.key?(name)
      case name
      when :__fpga_tag then "V(3, (#{val(args[0])}).t)"
      when :__fpga_addr, :__fpga_int then "V(3, #{a[0]})"
      when :__fpga_obj then "V(7, #{a[0]})"
      when :__fpga_mkval then "V((uint32_t)#{a[0]}, #{a[1]})"
      when :__fpga_ld8 then "V(3, LD8C(#{a[0]}))"
      when :__fpga_ld32 then "V(3, LD32C(NOT_DEVICE(#{a[0]})))"
      when :__fpga_ldv then "V(GETT((uint32_t)#{a[0]}), GETP((uint32_t)#{a[0]}))"
      when :__fpga_hi then "V(3, #{a[0]} >> 32)"
      when :__fpga_lo then "V(3, #{a[0]} & 0xFFFFFFFFu)"
      when :__fpga_image then "V(3, LD32C(#{a[0]} * 4))"
      when :__fpga_shl then "V(3, shift(#{a[0]}, (int64_t)#{a[1]}))"
      when :__fpga_shr then "V(3, shift(#{a[0]}, -(int64_t)#{a[1]}))"
      when :__fpga_rem then "V(3, ({ const int64_t x_ = (int64_t)#{a[0]}, y_ = (int64_t)#{a[1]}; if (y_ == 0) #{no}; y_ == -1 ? 0 : x_ % y_; }))"
      when :__fpga_clz then "V(3, (uint32_t)#{a[0]} ? __builtin_clz((uint32_t)#{a[0]}) : 32)"
      when *BITS.keys then "V(3, #{a[0]} #{BITS[name]} #{a[1]})"
      when :__fpga_core then "V(7, LD32C(LD32C(#{L::IMG.fetch(:core_classes) * 4}) + #{a[0]} * 4))"
      when :__fpga_reg then "V(GETT(vm->trap_base + (uint32_t)#{a[0]} * 16), GETP(vm->trap_base + (uint32_t)#{a[0]} * 16))"
      when :__fpga_ci then "V(3, vm->trap_ci)"
      when :__fpga_irep then "V(3, LD32C(LD32C(vm->trap_ci + #{L::CI_PROC}) + #{L::P_BODY}))"
      when :__fpga_setreg
        x = hold("val_t", val(args[1]))
        store("PUTV(vm->trap_base + (uint32_t)#{a[0]} * 16, #{x}.t, #{x}.p)")
      when :__fpga_obj_alloc
        p = hold("uint32_t", "obj_alloc(M, (uint32_t)#{a[0]}, (uint32_t)#{a[1]})")
        put("if (!#{p}) #{no};")
        @gives ||= !@dirty
        @dirty = @stores = true
        "V(3, #{p})"
      when :__fpga_fill then store("fill(M, (uint32_t)#{a[0]}, (int)#{a[1]}, (int64_t)#{a[2]})")
      when :__fpga_copy then store("copy(M, (uint32_t)#{a[0]}, (uint32_t)#{a[1]}, (int64_t)#{a[2]})")
      when :__fpga_mcache_clear then store("MC_CLEAR()")
      when :__fpga_st8 then store("ST8C(#{a[0]}, #{a[1]})")
      when :__fpga_st32 then store("ST32C(NOT_DEVICE(#{a[0]}), #{a[1]})")
      when :__fpga_stv
        at = hold("uint64_t", raw(args[0]))
        x = hold("val_t", val(args[1]))
        store("PUTV((uint32_t)#{at}, #{x}.t, #{x}.p)")
      else helper(name.to_s, args)
      end
    end

    def store(c)
      @dirty = @stores = true
      put("#{c};")
      "V(0, 0)"
    end

    def helper(name, args, me = "self")
      return give_up(name) if !@defs.key?(name) || (@sure && NEVER.include?(name)) || rest(@defs[name])
      ps = (@defs[name].parameters&.requireds || []).map(&:name)
      known = ps.zip(args).filter_map { |k, x| [k, false] if x.is_a?(Prism::FalseNode) }.to_h # 今は false だけ (true の道は、作る側で重い)
      f = begin
        fn(name, known, sure: @sure, trap: @trap)
      rescue Unfit => e
        return give_up("#{name}: #{e.message}")
      end
      return give_up("#{name} with #{args.size} arguments") unless args.size.between?(f[:req], f[:req] + f[:opt])
      vs = args.map { |x| hold("val_t", val(x)) } + ["V(15, 0)"] * (f[:req] + f[:opt] - args.size)
      gives = f[:gives]
      if gives && RARE.include?(name)
        @dirty = true # 降りたら LOST
        gives = false
      end
      raise Unfit, "#{AFTER} (#{name})" if gives && @dirty && !@sure
      gives = false if @dirty
      @gives ||= gives
      t = tmp
      put("val_t #{t}; if (!#{f[:c]}(vm, M, #{me}#{vs.map { |v| ", #{v}" }.join}, &#{t})) #{no};")
      @dirty = @stores = true if f[:stores]
      t
    end
  end
end
if $PROGRAM_NAME == __FILE__
  n = VmGen::Nruby.new
  puts "native: #{n.names.join(' ')}", *n.skipped.map { |k, v| "skipped #{k}: #{v}" }
  puts n.source if ARGV[0] == "source"
end
