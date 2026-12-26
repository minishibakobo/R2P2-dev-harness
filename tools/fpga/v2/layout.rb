# v2 のコアの記憶の配置 (設計 §2・§3・§14)。起動の像の道具 (image.rb)、参照 (ref.rb)、firmware (fpga/firmware/、
# 定数は gen_layout が書く 00_layout.rb) が同じ値を使う。
#
# 記憶はバイト単位の番地 (32bit)。語は 4 バイト big endian (.mrb と同じ向き)。
require_relative "../mmio"

module FpgaV2
  module Layout
    # C: none (D02)
    WORD = 4

    # 値 (レジスタ 1 本、mruby の MRB_NO_BOXING の mrb_value) の tag。レジスタは {tag 4bit, 値 64bit}
    # C: include/mruby/boxing_no.h mrb_value (D01)
    TAG_NIL   = 0
    TAG_FALSE = 1
    TAG_TRUE  = 2
    TAG_INT   = 3 # 64bit の2の補数
    TAG_SYM   = 4 # シンボルの番号
    TAG_FLOAT = 5 # IEEE 754 double のビット
    TAG_UNDEF = 6 # mruby の MRB_TT_UNDEF (引数の既定値の印など)
    TAG_OBJ   = 7 # ヒープのオブジェクトの番地
    TAG_NAMES = %w[nil false true int sym float undef obj].freeze
    # 名前の無いシンボル (mruby の 0、.mrb の MRB_DUMP_NULL_SYM_LEN)
    # C: src/load.c MRB_DUMP_NULL_SYM_LEN
    NULL_SYM = 0xFFFF_FFFF

    # 記憶の中の値: 16 バイト = {tag (u32), 0 (u32), 上位 32bit, 下位 32bit}
    # C: include/mruby/boxing_no.h mrb_value (D01)
    VALUE = 16

    # オブジェクトの見出し (mruby の MRB_OBJECT_HEADER、object.h): +0 クラスの番地、+4 {flags 20bit << 12 | frozen << 11 | gc の色 3bit << 8 | tt}
    # C: include/mruby/object.h MRB_OBJECT_HEADER
    H_CLASS = 0
    H_FLAGS = 4
    HEADER = 8
    # 固定長の枠 (mruby の RVALUE に当たる)。見出し + 56 バイト
    # C: src/gc.c RVALUE (D03)
    SLOT = 64
    # 空いた枠 (gc.c の struct free_obj): 見出しの後ろに次の空きの番地
    # C: src/gc.c free_obj
    FREE_NEXT = 8

    # gc の色 (見出しの語の bit 8〜10、MRB_OBJECT_HEADER の gc_color:3)。RED は ROM の物 (像の中の firmware の Proc、D80)
    # C: src/gc.c GC_GRAY
    GC_GRAY = 0
    GC_WHITE_A = 1
    GC_WHITE_B = 2
    GC_BLACK = 4
    GC_WHITES = 3
    GC_COLOR_MASK = 7
    H_COLOR_SHIFT = 8
    # C: include/mruby/gc.h MRB_GC_RED
    GC_RED = 7
    # C: include/mruby/gc.h MRB_GC_STATE_ROOT
    MRB_GC_STATE_ROOT = 0
    MRB_GC_STATE_MARK = 1
    MRB_GC_STATE_SWEEP = 2
    # C: include/mruby/gc.h MRB_GC_ARENA_SIZE
    MRB_GC_ARENA_SIZE = 100
    MRB_GRAY_STACK_SIZE = 256
    # C: src/gc.c GC_STEP_SIZE
    GC_STEP_SIZE = 1024
    DEFAULT_GC_INTERVAL_RATIO = 200
    DEFAULT_GC_STEP_RATIO = 200
    MAJOR_GC_INC_RATIO = 120
    MAJOR_GC_TOOMANY = 10_000
    MRB_GC_MALLOC_THRESHOLD = 16 * 1024 * 1024

    # heap page (gc.c の mrb_heap_page): freelist、next、free_next、{old:1 region:1}、枠の並び。
    # 枠の数は組み込みの profile の MRB_HEAP_PAGE_SIZE (picoruby-mruby/mrbgem.rake、D26)
    # C: src/gc.c mrb_heap_page
    HP_FREELIST = 0
    HP_NEXT = 4
    HP_FREE_NEXT = 8
    HP_FLAGS = 12
    HP_OBJECTS = 16
    HP_OLD = 1
    HP_REGION = 2
    # C: include/mrbconf.h MRB_HEAP_PAGE_SIZE (D26)
    MRB_HEAP_PAGE_SIZE = 128
    # C: src/gc.c mrb_heap_page
    HEAP_PAGE = HP_OBJECTS + MRB_HEAP_PAGE_SIZE * SLOT
    # C: include/mruby/gc.h mrb_heap_region
    HR_BASE = 0
    HR_SIZE = 4
    HR_PAGE_COUNT = 8
    HR_NEXT = 12
    HEAP_REGION_SIZE = 16

    # tt (mruby の enum mrb_vtype と同じ番号、value.h の MRB_VTYPE_FOREACH の並び)
    # C: include/mruby/value.h MRB_VTYPE_FOREACH
    TT = {
      FALSE: 0, TRUE: 1, SYMBOL: 2, UNDEF: 3, FREE: 4, FLOAT: 5, INTEGER: 6, CPTR: 7, OBJECT: 8, CLASS: 9, MODULE: 10,
      SCLASS: 11, HASH: 12, CDATA: 13, EXCEPTION: 14, ICLASS: 15, PROC: 16, ARRAY: 17, STRING: 18, RANGE: 19, ENV: 20,
      FIBER: 21, STRUCT: 22, ISTRUCT: 23, BREAK: 24, COMPLEX: 25, RATIONAL: 26, BIGINT: 27, BACKTRACE: 28, SET: 29, SVAR: 30
    }.freeze

    # 型ごとの欄 (枠の中のバイト位置)。ポインタは 4 バイト、値は VALUE
    # RClass (class.h): 親、実行時のメソッド表、ROM のメソッド表 (build の時)、定数と iv の表、名前 (シンボル)、入れ物 (outer)
    # C: include/mruby/class.h RClass (D04)
    C_SUPER = 8
    C_MT    = 12
    C_ROM   = 16
    C_IV    = 60 # 定数とクラスのインスタンス変数 (mruby と同じく iv の表に)。IV と同じ位置
    C_NAME  = 24
    C_OUTER = 28 # 入れ物のクラス。特異クラスでは付いているオブジェクト (mruby の __attached__)
    # RObject: iv の表
    # C: include/mruby/object.h RObject (D06)
    O_IV = 60
    # iv の表 (インスタンス変数と定数) は、iv を持てる型 (mruby の obj_iv_p: OBJECT CLASS MODULE SCLASS HASH CDATA EXCEPTION) の枠の
    # この位置 (最後の語)。表: 見出し {数, 容量, 行の並び} と、行 {シンボル (u32), 空き 4 バイト, 値 (VALUE)} (24 バイト)。空きはシンボル MT_EMPTY
    # C: src/variable.c iv_tbl (D06)
    IV = 60
    IV_ENTRY = 24
    IV_VAL = 8 # 行の中の値 (8 バイト境界に置く。回路の値の口は 64 bit ずつ読む)
    # RData (data.h): type (mrb_data_type の番号、D108) と data (C の構造体の番地)。iv の表は IV
    # C: include/mruby/data.h RData
    D_TYPE = 8
    D_DATA = 12
    # mrb_data_type の番号 (C は構造体の番地。firmware は番号で struct_name と dfree を引く、D108)
    # C: picoruby-env/src/mruby/env.c mrb_env_type
    DATA_TYPE_ENV = 1
    # C: mrbgems/mruby-task/src/task.c mrb_task_type
    DATA_TYPE_TASK = 2
    # C: mrbgems/mruby-task/src/task_queue.c mrb_task_queue_type
    DATA_TYPE_TASK_QUEUE = 3
    # C: picoruby-time/src/mruby/time.c mrb_time_type
    DATA_TYPE_TIME = 4
    # C: picoruby-time/src/mruby/time.c mrb_time_methods_type
    DATA_TYPE_TIME_METHODS = 5
    # C: picoruby-regexp/src/mruby/regexp.c regexp_type
    DATA_TYPE_REGEXP = 6
    # C: picoruby-regexp/src/mruby/regexp.c match_data_type
    DATA_TYPE_MATCH_DATA = 7
    # C: src/variable.c gv_virtual_type
    DATA_TYPE_GV_VIRTUAL = 8
    # PICORB_TIME (picoruby-time の data): newlib の struct tm (9 つの int)、unixtime_us (int64_t、上の語と下の語、D01)、
    # timezone (long、秒の西への差)、utc と fixed (uint8_t)。56 バイト
    # C: picoruby-time/src/mruby/time.c PICORB_TIME
    TM_SEC = 0
    TM_MIN = 4
    TM_HOUR = 8
    TM_MDAY = 12
    TM_MON = 16
    TM_YEAR = 20
    TM_WDAY = 24
    TM_YDAY = 28
    TM_ISDST = 32
    TIME_US = 40
    TIME_TZ = 48
    TIME_UTC = 52
    TIME_FIXED = 53
    TIME_SIZE = 56
    # RIStruct (istruct.h): 見出しの後ろに ISTRUCT_DATA_SIZE (32bit の板は 12) バイトの中身
    # C: include/mruby/istruct.h RIStruct
    ISTRUCT_DATA = 8
    # RSvar (internal.h): slots (MRB_SVAR_MAX 個の値の並びの番地)
    # C: include/mruby/internal.h RSvar
    SV_SLOTS = 8
    # C: include/mruby/internal.h MRB_SVAR_MAX
    MRB_SVAR_MAX = 2
    # C: include/mruby/internal.h MRB_SVAR_BACKREF
    MRB_SVAR_BACKREF = 1
    # env が閉じた時に locals の後ろに svar の slot を持つ印 (flags の bit 15、見出しの語の bit 27)
    # C: include/mruby/internal.h MRB_ENV_SVAR_BIT
    ENV_SVAR = 1 << 27
    # RString: 長さ (バイト)、容量、中身の番地
    # C: include/mruby/string.h RString (D04)
    S_LEN  = 8
    S_CAPA = 12
    S_PTR  = 16
    # 短い中身は枠の中に置く (string.h の RSTRING_EMBED。S_PTR は枠の中の番地)。S_EMBED は NUL を除くバイト数
    # C: include/mruby/string.h RSTRING_EMBED_LEN_MAX (D04)
    S_EMBED_AT = 24
    S_EMBED = 39
    # 文字列の encoding の印 (string.h の MRB_STR_ENCODING_SHIFT は 11、BINARY は 1)。flags の bit 11 は見出しの語の bit 23。
    # coderange の印 (flags の bit 9〜10) は持たない (D111)
    # C: include/mruby/string.h MRB_STR_ENCODING_BINARY
    STR_BINARY = 1 << 23
    # RArray: 長さ、容量、中身 (VALUE の並び) の番地
    # C: include/mruby/array.h RArray (D04)
    A_LEN  = 8
    A_CAPA = 12
    A_PTR  = 16
    # 短い中身は枠の中に置く (array.h の MRB_ARY_EMBED。A_PTR は枠の中の番地)
    # C: include/mruby/array.h MRB_ARY_EMBED_LEN_MAX (D04)
    A_EMBED_AT = 32
    A_EMBED = 2
    # C: src/array.c ARY_DEFAULT_LEN
    ARY_DEFAULT_LEN = 4
    # RRange (range.h、MRB_NO_BOXING なので MRB_RANGE_EMBED でない形): edges (beg と end の値 2 つの領域の番地)、excl。
    # 初期化の印は flags の bit 0 (RANGE_INITIALIZED_FLAG)
    # C: include/mruby/range.h RRange (D04)
    RG_EDGES = 8
    RG_EXCL = 12
    # C: include/mruby/range.h RANGE_INITIALIZED_FLAG
    RANGE_INITIALIZED_FLAG = 1
    # RHash (hash.h の MRB_32BIT の形): size、hsh (ar は hash_entry の並びの番地、ht は hash_table の番地)。iv の表は IV (D06)。
    # ar の ea_capa と ea_n_used、ht の ib_bit は見出しの flags (H_FLAGS_SHIFT から上) に置く (32bit の DEFINE_FLAG_ACCESSOR)
    # C: include/mruby/hash.h RHash (D04)
    HS_SIZE = 8
    HS_HSH = 12
    # hash_table (hash.c、MRB_32BIT): ea の番地、ea_capa、ea_n_used、ib (uint32_t の並び) の先頭
    # C: src/hash.c hash_table
    HT_EA = 0
    HT_EA_CAPA = 4
    HT_EA_N_USED = 8
    HT_IB = 12
    # hash_entry (hash.c): key と val の値 2 つ。消した行は key が undef
    # C: src/hash.c hash_entry
    HASH_ENTRY = 32
    HE_KEY = 0
    HE_VAL = 16
    # flags の bit (hash.h)。ar の ea_capa は bit 0〜4、ea_n_used は bit 5〜9、ht の ib_bit は bit 0〜4
    # C: include/mruby/hash.h MRB_HASH_AR_EA_CAPA_MASK
    MRB_HASH_AR_EA_CAPA_MASK = 31
    MRB_HASH_AR_EA_N_USED_SHIFT = 5
    MRB_HASH_AR_EA_N_USED_MASK = 992
    MRB_HASH_IB_BIT_MASK = 31
    MRB_HASH_DEFAULT = 1024
    MRB_HASH_PROC_DEFAULT = 2048
    MRB_HASH_HT = 4096
    MRB_HASH_COMPARE_BY_IDENTITY = 8192
    # hash.c の大きさの定数 (IB_INIT_BIT は ib_upper_bound_for(16) <= AR_MAX_SIZE なので 5、EA_MAX_CAPA は IB_MAX_CAPA - 2)
    # C: src/hash.c AR_MAX_SIZE
    AR_MAX_SIZE = 16
    AR_DEFAULT_CAPA = 4
    IB_INIT_BIT = 5
    IB_TYPE_BIT = 32
    EA_N_RESERVED_INDICES = 2
    EA_MAX_INCREASE = 65_535
    EA_MAX_CAPA = 2_147_483_646
    # struct h_check_modified (hash.c): flags、tbl、ht_ea_capa、ht_ea、size
    # C: src/hash.c h_check_modified
    HCM_FLAGS = 0
    HCM_TBL = 4
    HCM_EA_CAPA = 8
    HCM_EA = 12
    HCM_H_SIZE = 16
    HCM_SIZE = 20
    # C: src/hash.c H_CHECK_MODIFIED_FLAGS_MASK
    H_CHECK_MODIFIED_FLAGS_MASK = 4127
    # 見出しの語の frozen の bit (MRB_OBJECT_HEADER の frozen:1、tt 8bit と gc の色 3bit の上)
    # C: include/mruby/object.h MRB_OBJECT_HEADER
    H_FROZEN = 2048
    # RProc (proc.h): irep の番地か primitive の番号、上の Proc、env、target_class、flags
    # C: include/mruby/proc.h RProc (D15)
    P_BODY   = 8
    P_UPPER  = 24
    P_ENV    = 16
    P_TCLASS = 20
    P_FLAGS  = 12
    PROC_IREP = 0 # flags の下位 2bit: 本体の種類
    PROC_PRIM = 1
    PROC_IVGET = 2 # attr_reader (本体はシンボル @x)
    PROC_IVSET = 3 # attr_writer
    # mruby の proc.h の flags を同じ値で (下位 2bit の種類 (D15) と重ならない)
    # C: include/mruby/proc.h MRB_PROC_STRICT
    PROC_STRICT = 256
    PROC_ORPHAN = 512
    PROC_ENVSET = 1024
    PROC_SCOPE  = 2048
    # 別名の Proc (class.c の mrb_alias_method): body は元の名前、upper は元の Proc、target_class は見つかったクラス
    # C: include/mruby/proc.h MRB_PROC_ALIAS
    PROC_ALIAS  = 8192
    PROC_CREF   = 16_384
    PROC_METHOD_FLAGS = PROC_STRICT | PROC_SCOPE | PROC_CREF # vm.c の vm_define_method と mrb_method_proc_new

    # 命令の番号 (ops.h の OPCODE の並び。mrb_proc_arity が irep の最初の命令を見、irep_keyreq_p がキーワードの命令を読む)
    # C: include/mruby/ops.h OPCODE
    OP_JMP = 38
    OP_JMPIF = 39
    OP_ENTER = 57
    OP_KEY_P = 58
    OP_KARG = 60
    OP_EXT1 = 115
    OP_EXT2 = 116
    OP_EXT3 = 117

    # REnv (proc.h): 見出し + stack (値の並びの番地) + cxt (mrb_context、0 は閉じた env) + mid。
    # 長さ (下 8bit) と blk の位置 (8〜13bit) は見出しの flags (H_FLAGS の 12bit から、MRB_ENV_LEN / MRB_ENV_BIDX)
    # C: include/mruby/proc.h REnv
    E_STACK = 8
    E_CXT   = 12
    E_MID   = 16
    H_FLAGS_SHIFT = 12
    # クラスの flags の下 5bit はインスタンスの tt (class.h の MRB_INSTANCE_TT_MASK)。見出しの語では H_FLAGS_SHIFT から
    # C: include/mruby/class.h MRB_INSTANCE_TT_MASK
    INSTANCE_TT_MASK = 0x1F
    # クラスの flags の印 (class.h)。見出しの語では H_FLAGS_SHIFT だけ上 (flags の bit 17 / 18 / 19 は語の bit 29 / 30 / 31)
    # C: include/mruby/class.h MRB_FL_CLASS_IS_INHERITED
    CLASS_IS_INHERITED = 1 << 29
    # C: include/mruby/class.h MRB_FL_CLASS_IS_ORIGIN
    CLASS_IS_ORIGIN = 1 << 30
    # C: include/mruby/class.h MRB_FL_CLASS_IS_PREPENDED
    CLASS_IS_PREPENDED = 1 << 31
    # iv の枠が無い型 (String ほか) の物が、側の表 (mrb->giv) に iv の表を持つ印。見出しの語では flags の bit 19 = 語の bit 31 (internal.h の MRB_FL_HAS_GIV)
    # C: include/mruby/internal.h MRB_FL_HAS_GIV
    MRB_FL_HAS_GIV = 1 << 31
    # C: include/mruby/class.h MRB_FL_CLASS_EQ_DEFINED
    CLASS_EQ_DEFINED = 1 << 28
    # private_constant / deprecate_constant が定数に印を付けた (印は隠れた iv の __const_flags__ の Hash)。flags の bit 9 は語の bit 21
    # C: include/mruby/class.h MRB_FL_CLASS_CONST_FLAGS
    CLASS_CONST_FLAGS = 1 << 21
    # C: include/mruby/internal.h MRB_CONST_PRIVATE
    CONST_PRIVATE = 1
    # C: include/mruby/internal.h MRB_CONST_DEPRECATED
    CONST_DEPRECATED = 2
    # 例外の flags の印 (error.c、raise が cause: を渡された例外)。flags の bit 17 は語の bit 29
    # C: src/error.c EXC_CAUSE_GIVEN
    EXC_CAUSE_GIVEN = 1 << 29
    # bop の bit (mruby.h の MRB_BOP_*): Integer の + - * / == < <= > >= が 0〜8、Float が 9〜17、Symbol#== が 18、nil / true / false の == が 19
    # C: include/mruby.h MRB_BOP_COUNT
    BOP_COUNT = 9
    # C: include/mruby.h MRB_BOP_SYMBOL_EQ_SLOT
    BOP_SYMBOL_EQ_SLOT = 18
    # C: include/mruby.h MRB_BOP_NIL_TRUE_FALSE_EQ
    BOP_NIL_TRUE_FALSE_EQ = 1 << 19

    # RException (error.h): 見出し + mesg (RString か 0) + backtrace (0 か RArray)。iv の表は IV (D06)
    # C: include/mruby/error.h RException (D04)
    EX_MESG = 8
    EX_BACKTRACE = 12
    # RBacktrace (internal.h): 見出し + len + locations (mrb_backtrace_location の並びの番地)
    # C: include/mruby/internal.h RBacktrace
    BT_LEN = 8
    BT_LOCATIONS = 12
    # mrb_backtrace_location (internal.h): method_id、idx、irep
    # C: include/mruby/internal.h mrb_backtrace_location
    LOC_MID = 0
    LOC_IDX = 4
    LOC_IREP = 8
    LOC_SIZE = 12
    # RBreak (error.h): 見出し + ci_break_index (cibase からの ci の数) + val。tag は flags の 8〜10bit (vm.c の RBREAK_TAG_BIT_OFF)
    # C: include/mruby/error.h RBreak (D04)
    BRK_INDEX = 8
    BRK_VAL = 16
    # C: src/vm.c RBREAK_TAG_BIT_OFF
    RBREAK_TAG_BIT_OFF = 8
    RBREAK_TAG_BREAK = 0
    RBREAK_TAG_JUMP = 1
    RBREAK_TAG_STOP = 2
    # catch handler の行 (irep.h の mrb_irep_catch_handler): type (1)、begin / end / target (big endian の 4 バイト)。type は 0 rescue、1 ensure
    # C: include/mruby/irep.h mrb_irep_catch_handler
    CATCH_ENTRY = 13
    MRB_CATCH_RESCUE = 0
    MRB_CATCH_ENSURE = 1

    # メソッド表 (ROM も実行時も同じ形): 見出し {数 (u32), 容量 (u32), 行の並びの番地 (u32)} と、行 {シンボル (u32), 値 (u32)} × 容量。
    # 開番地法 (位置 = シンボル & (容量 - 1) から1行ずつ)、空きはシンボル 0xFFFFFFFF。見出しと行を分けるのは、表を大きくしても
    # 見出しの番地が変わらないため (module の iclass が同じ見出しを指す。mruby の iclass->mt = m->mt と同じ)。
    # 値はメソッド表では Proc の番地、特権の primitive の表では primitive の番号
    # C: src/class.c mrb_mt_tbl (D05)
    MT_COUNT = 0
    MT_CAPA  = 4
    MT_ROWS  = 8
    MT_HEAD  = 16 # 後ろに続けて置く行を 8 バイト境界に
    MT_ENTRY = 8
    MT_EMPTY = 0xFFFF_FFFF
    # remove_method が実行時の表に置く印 (MRB_MT_REMOVED_P: ROM の表を引かず、親へ進む)。undef は値 0 (MRB_METHOD_UNDEF_P: 親もたどらない)。
    # Proc の番地は 8 の倍数なので 4 は Proc と重ならない
    # C: include/mruby/class.h MRB_MT_REMOVED_P
    MT_REMOVED = 4
    # メソッド表の値の下位 2bit は可視性 (Proc の番地は 8 の倍数)。mruby の MRB_METHOD_VISIBILITY
    # C: src/class.c MRB_METHOD_PRIVATE_FL (D05)
    VIS_PUBLIC = 0
    VIS_PRIVATE = 1
    VIS_PROTECTED = 2
    VIS_MASK = 3

    # irep (mruby の mrb_irep、irep.h)。記憶の中の構造体 (オブジェクトではない)
    # C: include/mruby/irep.h mrb_irep
    I_NLOCALS = 0  # u16 nlocals, u16 nregs
    I_NREGS   = 2
    I_ILEN    = 4  # iseq のバイト数
    I_ISEQ    = 8  # iseq の番地 (.mrb の中を指す)
    I_POOL    = 20 # pool (VALUE の並び。文字列は RString ではなく {長さ, 番地} の印を持つ、下の POOL_STR)
    I_PLEN    = 16
    I_SYMS    = 12 # シンボルの番号 (u32) の並び
    I_SLEN    = 24
    I_REPS    = 28 # 子 irep の番地 (u32) の並び
    I_RLEN    = 32
    I_CATCH   = 36 # catch handler の並び (.mrb の中を指す、13 バイトずつ)
    I_CLEN    = 40
    I_DEBUG   = 44 # debug 情報 (mrb_irep_debug_info の番地、0 は無し)
    I_REFCNT  = 48 # u16 参照の数 (state.c の mrb_irep_incref / mrb_irep_decref、計画 S6)
    I_FLAGS   = 50 # u8 MRB_ISEQ_NO_FREE / MRB_IREP_NO_FREE
    I_LV      = 52 # 局所変数の名前 (シンボルの番号 (u32) の nlocals - 1 個の並び、名前の無い register は NULL_SYM) の番地、0 は無し
    IREP = 56
    # C: include/mruby/irep.h MRB_ISEQ_NO_FREE
    MRB_ISEQ_NO_FREE = 1
    MRB_IREP_NO_FREE = 2
    MRB_IREP_STATIC = 3
    # mrb_irep_debug_info (debug.h): pc_count、flen、files (mrb_irep_debug_info_file の番地の並び)
    # C: include/mruby/debug.h mrb_irep_debug_info
    DI_PC_COUNT = 0
    DI_FLEN = 4
    DI_FILES = 8
    DI_SIZE = 12
    # mrb_irep_debug_info_file (debug.h): start_pos、filename_sym、line_entry_count、line_type、lines
    # C: include/mruby/debug.h mrb_irep_debug_info_file
    DF_START_POS = 0
    DF_FILENAME = 4
    DF_COUNT = 8
    DF_TYPE = 12
    DF_LINES = 16
    DF_SIZE = 20
    # pool の文字列: tag = TAG_UNDEF、上位 = 長さ、下位 = バイト列の番地 (STRING 命令が RString を作る)

    # 組み込みのクラスの表 (像の core_classes): 0〜7 は即値の tag のクラス、その後は回路が作るオブジェクトのクラス
    # C: include/mruby.h mrb_state (D18)
    CORE_ARRAY  = 8
    CORE_STRING = 9
    CORE_PROC   = 10
    CORE_HASH   = 11
    CORE_RANGE  = 12
    CORE_OBJECT = 13
    CORE_CLASS  = 14
    CORE_MODULE = 15
    CORE_COUNT  = 16

    # 番地 0 は mrb_state (mruby.h の struct mrb_state の欄を同じ順で。使う欄だけ、jmp は無い)。語の番号 (番地 = 4 × 番号)。
    # gc_* は mrb_state.gc (gc.h の struct mrb_gc) の欄。symtbl / symcapa / symidx はシンボル表 (D07: FNV の開番地法、行 8 バイト {名前の番地, 長さ})
    # 欄は [名前, 語の数] の並びで書き、番号は並びから数える (欄を足しても手で付け直さない)。mrb_int は上と下の 2 語 (名前と名前_lo)
    # C: include/mruby.h mrb_state
    IMG_FIELDS = [
      [:c, 1], [:root_c, 1], [:globals, 1], [:exc, 1], [:top_self, 1],
      [:object_class, 1], [:class_class, 1], [:module_class, 1], [:proc_class, 1], [:string_class, 1], [:array_class, 1],
      [:hash_class, 1], [:range_class, 1], [:float_class, 1], [:integer_class, 1], [:true_class, 1], [:false_class, 1],
      [:nil_class, 1], [:symbol_class, 1], [:kernel_module, 1],
      # mrb_state.gc (struct mrb_gc) の欄を gc.h の順で。bitfield は 1 語ずつ (D02)。MRB_GC_FIXED_ARENA 無し (arena は番地と容量)
      # gc_gray_stack は 1024 語の場所を取り、使うのは MRB_GRAY_STACK_SIZE まで (狭めると後ろの番号が全部ずれる)
      # C: include/mruby/gc.h mrb_gc
      [:gc_root, 1], [:gc_heaps, 1], [:gc_free_heaps, 1], [:gc_sweeps, 1], [:gc_regions, 1],
      [:gc_gray_stack, 1024], [:gc_gray_stack_top, 1], [:gc_gray_overflow, 1], [:gc_live, 1], [:gc_live_after_mark, 1],
      [:gc_debt, 1], [:gc_debt_lo, 1], [:gc_oldgen_threshold, 1], [:gc_state, 1], [:gc_interval_ratio, 1], [:gc_step_ratio, 1],
      [:gc_current_white_part, 1], [:gc_iterating, 1], [:gc_disabled, 1], [:gc_generational, 1], [:gc_full, 1],
      [:gc_collecting, 1], [:gc_auto_step, 1], [:gc_sched_driven, 1], [:gc_step_limit, 1], [:gc_malloc_increase, 1],
      [:gc_malloc_threshold, 1], [:gc_debt_limit, 1], [:gc_debt_limit_lo, 1], [:gc_arena, 1], [:gc_arena_capa, 1],
      [:gc_arena_idx, 1],
      [:symidx, 1], [:symtbl, 1], [:symcapa, 1], [:eException_class, 1], [:eStandardError_class, 1], [:nomem_err, 1],
      [:stack_err, 1], [:arena_err, 1],
      # 像だけの欄 (D18): 印、ヒープの範囲、組み込みのクラスの表、firmware の入口、programs、primitive の表、mrblib の .mrb (0 は無し)
      [:magic, 1], [:version, 1], [:heap_start, 1], [:heap_end, 1], [:core_classes, 1], [:fw_entry, 1], [:programs, 1],
      [:nprograms, 1], [:prims, 1], [:mrblib, 1],
      # mrb_state.nan_serial (NaN の通し番号、uint64_t を上と下の 2 語で。C の並びでは gc の後、D18)
      [:nan_serial, 1], [:nan_serial_lo, 1],
      # mrb_state.bop_redefined (演算子の再定義の印の bit) と bop_builtin (起動の時のメソッド表の値の並び、19 語の番地。0 は起動の途中)
      [:bop_redefined, 1], [:bop_builtin, 1],
      # mrb_state.task (mruby.h の mrb_task_state、mruby-task): queues[4] (dormant、ready、waiting、suspended)、tick、wakeup_tick、switching。
      # main_task は Task.current が作る main の task (0 は無し)。scheduler_lock、loop_running、exception_as_result は後ろに足した (番号を付け直さない)
      # C: include/mruby.h mrb_task_state
      [:task_q_dormant, 1], [:task_q_ready, 1], [:task_q_waiting, 1], [:task_q_suspended, 1], [:task_tick, 1],
      [:task_wakeup_tick, 1], [:task_switching, 1], [:task_main_task, 1],
      # picoruby-machine の src/heap.c の static (picorb_heap_estalloc、picorb_heap_start、picorb_heap_end)。像だけの欄 (D18、計画 S6-1)
      [:est_heap, 1], [:est_heap_start, 1], [:est_heap_end, 1],
      # mrb_gc の reclaim_hold と giv_proc、mrb_state の giv (iv の枠が無い型の側の表の khash、variable.c)。番号を付け直さないよう後ろに足した (計画 S6-4)
      # C: include/mruby/gc.h mrb_gc
      [:gc_reclaim_hold, 1], [:gc_giv_proc, 1],
      # C: include/mruby.h mrb_state
      [:giv, 1],
      # stress (D87): N 回の確保ごとに mrb_full_gc (C の MRB_GC_STRESS は毎回で N = 1 が同じ)。0 は無し。像だけの欄 (D18)。
      # gc_stress_programs: 起動 (mrblib まで) の後、プログラムの前に firmware が gc_stress へ写す N (計画 S6 §9.2 の「起動の後から」)。
      # gc_stress_incremental: 1 なら stress は full GC でなく incremental の 1 step (step_limit 16、generational 無し) か minor GC の 1 周 (generational)
      # C: none (D87)
      [:gc_stress, 1], [:gc_stress_count, 1], [:gc_stress_programs, 1], [:gc_stress_incremental, 1],
      # picoruby-env の rp2040 の port の static (TZ の秒の西への差、picoruby-time が読む)。像だけの欄 (D18、計画 S7-2)
      # C: picoruby-env/ports/rp2040/env.c timezone_offset
      [:env_timezone_offset, 1],
      # mrb_state.task の scheduler_lock (同期の実行の数)、loop_running (mrb_task_run の loop の中)、exception_as_result (task の捕まらない例外を値で返す)。
      # 番号を付け直さないよう後ろに足した (計画 S7-6)
      # C: include/mruby.h mrb_task_state
      [:task_scheduler_lock, 1], [:task_loop_running, 1], [:task_exception_as_result, 1],
      # mrb_state.task の raise (Task#raise の例外を mrb_vm_exec へ渡す、0 は無し)。番号を付け直さないよう後ろに足した (計画 S7-6c)
      # C: include/mruby.h mrb_task_state
      [:task_raise, 1],
      # mruby-task の task_queue.c の static (task_error_class_、wait_retry_、wait_timeout_ の物の番地)。像だけの欄 (D18)
      # C: mrbgems/mruby-task/src/task_queue.c task_error_class_
      [:task_queue_error_class, 1], [:task_queue_wait_retry, 1], [:task_queue_wait_timeout, 1],
      # mrb_state.svar_used (特別な変数を一度でも書いたか)。番号を付け直さないよう後ろに足した (計画 S7-9)
      # C: include/mruby.h mrb_state
      [:svar_used, 1],
      # vm.c の svar_owner_from の出力の引数 (*cip、*ocp、*envp)。GC の印の途中でも呼ぶので確保しない置き場 (D171)
      # C: none (D171)
      [:svar_owner, 3],
      # task.c の task_gone_context (Fiber.current の物が task より長く生きた時に指す、終わった context)。status だけ MRB_TASK_STOPPED。
      # 像だけの欄 (D18)、mrb_context の 9 語
      # C: mrbgems/mruby-task/src/task.c task_gone_context
      [:task_gone_context, 9],
      # mrb_state.task の scheduler_hook (C の関数の番地の代わりに、firmware の def の名前のシンボル。0 は無し) と scheduler_hook_ud (整数の語)。
      # 番号を付け直さないよう後ろに足した (計画 段 6)
      # C: include/mruby.h mrb_task_state
      [:task_scheduler_hook, 1], [:task_scheduler_hook_ud, 1],
      # mrb_notimplement_m の Proc の番地 (MRB_METHOD_NOTIMPL_P が比べる)。像を作る時に置く
      # C: src/class.c mrb_notimplement_m
      [:notimplement_m, 1],
      # mrb_state.idx_class (添字の命令の近道が答えてよいクラス、MRB_IDX_OP_* の順。再定義されたら 0) と idx_builtin (起動の時のメソッド表の値の
      # 並び、8 語の番地。0 は起動の途中)
      # C: include/mruby.h mrb_state
      [:idx_class, 8], [:idx_builtin, 1],
      # 回路が番号で引く表: 罠の {Proc の番地, シンボル} (Image::HW_TRAPS) と、命令が名前で送るシンボル (Image::HW_SYMS)
      # C: none (D11)
      [:hw_traps, 1], [:hw_syms, 1],
      # mrb_gc の gray_rescan (灰色の物を積み直す途中の page、0 は無し)。番号を付け直さないよう後ろに足した
      # C: include/mruby/gc.h mrb_gc
      [:gc_gray_rescan, 1],
      # picoruby-regexp の正規表現の literal の置き場 (regexp.c の static の rx_slots の配列の番地と rx_next)。像だけの欄 (D18)
      # C: picoruby-regexp/src/mruby/regexp.c regexp_cached
      [:rx_slots, 1], [:rx_next, 1],
      # picoruby-psg の static: 列 (rb.buf) が在るか (select_pwm から deinit まで)、A4 の周波数 (double の上と下の語)、音程の表 (period × 256)。像だけの欄 (D18)
      # C: picoruby-psg/src/mruby/psg.c psg_period_q8
      [:psg_open, 1], [:psg_a4, 1], [:psg_a4_lo, 1], [:psg_period_q8, 128],
      # mrb_state.const_cache (定数の cache)。{irep, シンボル} と値の 16 バイト、8 バイトの余りで 1 行 32 バイト。irep 0 は空き。8 バイト境界 (layout の番号が偶数)
      # C: include/mruby.h mrb_const_cache_entry
      [:const_cache, 16 * 8]
    ].freeze
    # C: include/mruby.h mrb_state
    IMG = IMG_FIELDS.each_with_object({}) { |(name, n), h| h[name] = h.sum { |k, _| IMG_FIELDS.assoc(k)[1] } }.freeze
    # 板の MRB_CONST_CACHE_SIZE (MRB_CONSTRAINED_BASELINE_PROFILE の 16)
    # C: include/mrbconf.h MRB_CONST_CACHE_SIZE
    CONST_CACHE_SIZE = 16
    CONST_CACHE_ROW = 32
    IMG_WORDS = IMG_FIELDS.sum { |_, n| n } + 1
    # C: none (D18)
    IMG_MAGIC = "FPV2"
    IMG_VERSION = 2

    # mrb_context (mruby.h の struct mrb_context)。バイトの位置
    # C: include/mruby.h mrb_context
    CTX_PREV   = 0
    CTX_STBASE = 4
    CTX_STEND  = 8
    CTX_CI     = 12
    CTX_CIBASE = 16
    CTX_CIEND  = 20
    CTX_SVARS  = 24
    CTX_STATUS = 28
    CTX_FIB    = 32
    CTX_SIZE   = 36

    # mrb_callinfo (mruby.h)。バイトの位置、番地は 32bit。n は下 4bit (15 は 15 以上、D12)、kw は bit 4
    # vis は mruby の bit (下 2bit が可視性、bit 3 が module_function、internal.h の MRB_CI_VISIBILITY / MRB_CI_MODFUNC_P)
    # pc は iseq の中の絶対の番地、stack は窓の先頭の値の番地、u は target_class か REnv (計画 S4-1)
    # C: include/mruby.h mrb_callinfo
    CI_N     = 0
    CI_CCI   = 1
    CI_VIS   = 2
    CI_MID   = 4
    CI_PROC  = 8
    CI_BLK   = 12
    CI_STACK = 16
    CI_PC    = 20
    CI_U     = 24
    # cci の値 (vm.c の CINFO_*)
    # C: src/vm.c CINFO_DIRECT
    CINFO_NONE   = 0
    CINFO_SKIP   = 1
    CINFO_DIRECT = 2
    CI_MODFUNC_BIT = 8
    # C: include/mruby/internal.h MRB_CI_SET_VISIBILITY_BREAK
    CI_VISIBILITY_BREAK_BIT = 4
    # C: include/mruby/internal.h MRB_CI_SET_GIVEN_CLASS
    CI_GIVEN_CLASS_BIT = 16
    # mrb_callinfo の後ろの延長 (D11 罠の続き、D12 引数の数)。CI_CONT は続きの種類 (CONT_*)
    # C: none (D11)
    CI_CONT   = 3
    CI_ARGC   = 28
    CI_CA     = 32
    CI_CN     = 36
    CI_CSYM   = 40
    CI_CRET   = 44
    CI_CDST   = 48
    CI_CFCALL = 52
    # mrb_vm_exec / mrb_funcall_with_block の C の局所変数 ai (ai + 1、0 は無し) と、戻りで protect するかの bit (計画 S6-3)
    # C: none (D82)
    CI_AI     = 56
    CI_AI_PROTECT = 1 << 31
    # C: none (D11)
    CI_SIZE   = 64
    # C: src/vm.c MRB_CALL_LEVEL_MAX
    MRB_CALL_LEVEL_MAX = 512
    CONT_NONE    = 0 # 普通の戻り (呼んだ側の R[a] か dst へ)
    CONT_ADVANCE = 1 # 罠の命令を終えて次へ
    CONT_VALUE   = 3 # 罠の結果を R[a] へ (attr)
    CONT_BOOT    = 4 # 起動 (戻ったら止まる)
    CONT_RUN     = 5 # __fpga_run (結果を dst へ)
    CONT_KWSEND  = 6 # キーワード引数を Hash にまとめた罠の続き (まとめた後の SEND)
    CONT_BLKSEND = 7 # ブロックを Proc にした罠の続き (vm.c の ensure_block の後の SEND)
    CONT_ENTER   = 8 # 積んだフレームのために stack を伸ばした罠の続き (フレームを頭から走らせる、CI_CA は残すレジスタの数)
    # ci->kw (mrb_callinfo の kw の bit、CI_N の bit 4)
    CI_KW_BIT = 16

    # mrb_task (mruby-task の task.h) を同じ並びで。バイトの位置 (ポインタは 4 バイト、mrb_value は 16 バイトで 8 バイトの境界、D01 D02)。
    # wait は共用体 (wakeup_tick、join)。c は task の mrb_context (layout の CTX_*) をそのまま中に持つ
    # C: mrbgems/mruby-task/include/task.h mrb_task
    TK_NEXT        = 0
    TK_PRIORITY    = 4
    TK_STATUS      = 5
    TK_REASON      = 6
    TK_TIMESLICE   = 7
    TK_RAISE_MODE  = 8
    TK_RAISE_WOKEN = 9
    TK_NAME        = 16
    TK_WAKEUP      = 32
    TK_JOIN        = 32
    TK_QUEUE_TARGET = 32
    TK_QUEUE_WAKEUP = 36
    TK_SELF        = 40
    TK_RESULT      = 56
    TK_C           = 72
    TK_PARKED      = 108
    TK_RAISE       = 112
    TK_SIZE        = 120
    # C: mrbgems/mruby-task/include/task.h TASK_STACK_INIT_SIZE
    TASK_STACK_INIT_SIZE = 64
    # C: mrbgems/mruby-task/include/task.h TASK_CI_INIT_SIZE
    TASK_CI_INIT_SIZE = 4
    # task と fiber の context の上に残す余り (値の数と ci の数)。C の関数は C のスタックを使うが、その写しの firmware の helper と
    # 罠のフレームは context の stack と ci を使う。回路は、Ruby のフレームと名前で送ったフレームを積むたびに余りを確かめて伸ばす (D140)
    # C: none (D140)
    STACK_RESERVE = 512
    CI_RESERVE    = 48
    # C: src/vm.c MRB_STACK_GROWTH
    MRB_STACK_GROWTH = 128
    # C: src/vm.c MRB_STACK_MAX
    MRB_STACK_MAX = 0x40000 - 128
    # mrb_context の status (mruby.h の enum mrb_fiber_state)。task の context は CREATED で作り、終わると STOPPED (= TERMINATED)
    # C: include/mruby.h MRB_TASK_CREATED
    TASK_CREATED = 0
    # C: include/mruby.h MRB_TASK_STOPPED
    TASK_STOPPED = 5
    # mrb_context の status の Fiber の値 (mruby.h の enum mrb_fiber_state)
    # C: include/mruby.h mrb_fiber_state
    FIBER_CREATED     = 0
    FIBER_RUNNING     = 1
    FIBER_RESUMED     = 2
    FIBER_SUSPENDED   = 3
    FIBER_TRANSFERRED = 4
    FIBER_TERMINATED  = 5
    # RFiber (object.h): 見出しの後に context の番地。Fiber.current が持ち主でない context (root か task) に作った物の印
    # C: include/mruby/object.h RFiber
    FB_CXT = 8
    # MRB_FL_FIBER_BORROWED (1 << 0) を見出しの語の H_FLAGS_SHIFT の上に
    # C: include/mruby/object.h MRB_FL_FIBER_BORROWED
    FIBER_BORROWED = 4096
    # fiber の context は mrb_context の後ろに、その fiber の根の context (作った時に走っていた task か root の context、D183) を持つ
    # C: none (D183)
    FIBER_CTX_ROOT = 36
    # mrb_context の base_level (fiber を重ねた呼び出しの深さ、mrb_vm_context_nest)。task の context は持たない (0)
    # C: include/mruby.h mrb_context
    FIBER_CTX_BASE_LEVEL = 40
    FIBER_CTX_SIZE = 44
    # C: mrbgems/mruby-fiber/src/fiber.c FIBER_STACK_INIT_SIZE
    FIBER_STACK_INIT_SIZE = 64
    # C: mrbgems/mruby-fiber/src/fiber.c FIBER_CI_INIT_SIZE
    FIBER_CI_INIT_SIZE = 4
    # C: mrbgems/mruby-task/include/task.h MRB_TASK_STATUS_DORMANT
    TASK_STATUS_DORMANT   = 0
    TASK_STATUS_READY     = 2
    TASK_STATUS_RUNNING   = 3
    TASK_STATUS_WAITING   = 4
    TASK_STATUS_SUSPENDED = 8
    # C: mrbgems/mruby-task/include/task.h MRB_TASK_REASON_SLEEP
    TASK_REASON_NONE  = 0
    TASK_REASON_SLEEP = 1
    TASK_REASON_JOIN  = 4
    TASK_REASON_QUEUE = 8
    # Task#raise の来る所 (mrb_task.raise_mode)
    # C: mrbgems/mruby-task/include/task.h MRB_TASK_RAISE_NEVER
    TASK_RAISE_NEVER = 2
    # task_create_common の既定の priority (mrb_create_task の prio)
    # C: mrbgems/mruby-task/src/task.c mrb_create_task
    TASK_PRIORITY_DEFAULT = 128
    # build_config/fpga-tools.rb の MRB_TICK_UNIT と MRB_TIMESLICE_TICK_COUNT (ms と tick の数)
    # C: mrbgems/mruby-task/include/task.h MRB_TICK_UNIT
    TASK_TICK_UNIT = 4
    # C: mrbgems/mruby-task/include/task.h MRB_TIMESLICE_TICK_COUNT
    TASK_TIMESLICE = 3

    # 板のモデルの mmio (docs/superpowers/plans/2026-09-28-fpga-v2-s7-gems.md)。SDRAM (32 MB) の外。ピンは bit n = pin n。
    # 番地の正本は tools/fpga/mmio.rb (docs/spec.md §10「Chromatic の装置の番地」、rite_core と同じ表)
    # C: none (D102)
    MMIO_BASE           = FpgaMmio::BASE
    MMIO_GPIO_OUT       = FpgaMmio::GPIO_OUT
    MMIO_GPIO_DIR       = FpgaMmio::GPIO_DIR
    MMIO_GPIO_IN        = FpgaMmio::GPIO_IN
    MMIO_GPIO_PULL_UP   = FpgaMmio::GPIO_PULL_UP
    MMIO_GPIO_PULL_DOWN = FpgaMmio::GPIO_PULL_DOWN
    MMIO_TIMER_TICKS    = FpgaMmio::TIMER_TICKS
    MMIO_WFI            = FpgaMmio::WFI
    MMIO_IRQ            = FpgaMmio::IRQ
    # 板のモデルの乱数 (読むたびに次の 32bit。rp2040 の get_rand_32 の代わり、D161)
    # C: picoruby-random/ports/rp2040/random.c picorb_random_bytes (D161)
    MMIO_RNG            = FpgaMmio::RNG
    MMIO_IRQ_TICK       = FpgaMmio::IRQ_TICK
    # 画面の文字の表と音源 (docs/spec.md の番地の表、D191)
    MMIO_LCD_PUT        = FpgaMmio::LCD_PUT
    MMIO_PSG_SELECT     = FpgaMmio::PSG_SELECT
    MMIO_PSG_REG        = FpgaMmio::PSG_REG
    MMIO_PSG_MUTE       = FpgaMmio::PSG_MUTE
    # C: none (D101)
    GPIO_PINS = 32

    # estalloc (picoruby-machine の lib/estalloc、計画 S6-1)。組み込みの build の形: ESTALLOC_ADDRESS_24BIT、ESTALLOC_ALIGNMENT 8、
    # ESTALLOC_DEBUG 無し、ポインタ 32bit。ESTALLOC (stat、error_message、enter_critical、exit_critical) の欄
    # C: picoruby-machine/lib/estalloc/estalloc.h ESTALLOC
    EST_STAT_TOTAL = 0
    EST_STAT_USED = 4
    EST_STAT_FREE = 8
    EST_STAT_MAX_FREE = 12
    EST_STAT_FRAG = 16
    EST_ERROR_MESSAGE = 20
    # MEMORY_POOL: est、size、free_fli_bitmap (u16)、free_sli_bitmap (u8 × 11)、pad[3]、free_blocks (81 語)。見出しは 376 バイト
    # C: picoruby-machine/lib/estalloc/estalloc.c MEMORY_POOL
    MP_SIZE = 32
    MP_FLI_BITMAP = 36
    MP_SLI_BITMAP = 38
    MP_FREE_BLOCKS = 52
    # C: picoruby-machine/lib/estalloc/estalloc.c POOL_HEADER_SIZE
    POOL_HEADER_SIZE = 376
    # USED_BLOCK {size (u32)、pad[2]} は 8 バイト。FREE_BLOCK {size、next_free、prev_free、top_adrs} は 16 バイト
    # C: picoruby-machine/lib/estalloc/estalloc.c USED_BLOCK
    USED_BLOCK_SIZE = 8
    # C: picoruby-machine/lib/estalloc/estalloc.c FREE_BLOCK
    FB_NEXT_FREE = 4
    FB_PREV_FREE = 8
    FREE_BLOCK_SIZE = 16
    # C: picoruby-machine/lib/estalloc/estalloc.h ESTALLOC_ALIGNMENT
    ESTALLOC_ALIGNMENT = 8
    ALIGNMENT_MASK = 7
    # C: picoruby-machine/lib/estalloc/estalloc.c ESTALLOC_FLI_BIT_WIDTH
    ESTALLOC_FLI_BIT_WIDTH = 9
    ESTALLOC_SLI_BIT_WIDTH = 3
    ESTALLOC_IGNORE_LSBS = 5
    SIZE_FREE_BLOCKS = 80
    ESTALLOC_MIN_MEMORY_BLOCK_SIZE = 32
    MSB_BIT1_FLI = 0x8000
    MSB_BIT1_SLI = 0x80
  end
end
