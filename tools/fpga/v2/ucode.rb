# v2 のコア (fpga/rtl/rite_v2_core.sv) のマイクロ命令のアセンブラ。手順は fpga/v2/ucode/*.rb (この DSL で書いた Ruby コード)。
# 設計は docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md
#
#   label :ADD                                     手順の頭 (命令の名前なら、その命令の入口)
#   u val: [:rdx, :a]                              1 cycle 分。欄は下の FIELDS
#   u op: :add, a: :xp, b: :yp, val: [:wrt, :a, :int], jmpd: [:badadd, :add_slow]
require_relative "ops"
require_relative "layout"
require_relative "image"
require_relative "ref_consts"

module FpgaV2
  class Ucode
    class Error < StandardError; end

    WIDTH = 72
    DEPTH = 2048
    # 名前 → [下の bit, 幅]
    FIELDS = { target: [0, 11], cond: [11, 5], seq: [16, 3], unit: [19, 4], vtag: [23, 4], vsel: [27, 3], val: [30, 3], mem: [33, 4],
               imm: [37, 12], b: [49, 6], a: [55, 6], op: [61, 4], dst: [65, 5] }.freeze

    # 作業のレジスタ (0〜31)
    REGS = %i[z base ci proc irep iseq ctx stbase stend ciend ai heap cont2 resumed core traps
              t0 t1 t2 t3 t4 t5 t6 t7 w sym n ret_pc dst found fcall link].freeze
    # レジスタのほかの読み元 (32〜)
    SRCS = %i[mem xt xp yt yp opa opb opc a16 b16 c16 sb sbc sa pcn pc0 int_q mc_val mc_found opnum k b4].freeze
    OPS = %i[add sub and or xor shl shr sar bfx clz andi ori].freeze
    # val は値の口 (rdx / rdy 読み、wrx / wry 写し、wrt 決まった tag、wrb 条件を true / false に、wrg tag は x の値) (16 バイト)、vsel はその番地: 今のフレームの R[a]、R[a+1]、R[a+2]、R[b]、R[b+1]、R[c]、R[0] か演算器の結果
    VALS = %i[none rdx rdy wrx wry wrt wrb wrg].freeze
    VSELS = %i[a a1 a2 b b1 c self alu].freeze
    TAGS = { nil: 0, false: 1, true: 2, int: 3, sym: 4, float: 5, undef: 6, obj: 7 }.freeze
    MEMS = %i[none ld8 ld16 ld32 ld64 st8 st32 st64].freeze
    SEQS = %i[next jmp call ret done jmpd table jmpq].freeze
    CONDS = %i[always z nz neg nneg ltu geu lts ges mchit mcmiss fw nfw badint xbadint badadd xbadadd int_err
               xfalsy xtruthy xnil xnnil xobj xnobj].freeze
    UNITS = %i[none setpc mc_look mc_fill mc_clear mc_clear_id int setfw halt err putc setx].freeze

    L = Layout
    Insn = Struct.new(:fields, :where, keyword_init: true)

    attr_reader :labels, :consts, :code

    def initialize
      @labels = {}
      @consts = []
      @code = []
    end

    def self.build(files = Dir[File.expand_path("../../../fpga/v2/ucode/*.rb", __dir__)].sort)
      new.tap { |m| files.each { |f| m.instance_eval(File.read(f, encoding: "UTF-8"), f) } }
    end

    def label(name)
      raise Error, "label #{name} twice" if @labels.key?(name)
      @labels[name] = @code.size
    end

    # 罠の番号 (像の表 hw_traps の行)
    def trap_no(name) = Ops::NAMES.size + (Image::HW_TRAPS.index(name.to_s) || raise(Error, "no trap #{name}"))

    # 像の見出し (mrb_state) の欄の番地を b に出す
    def img(name) = k(Layout::IMG.fetch(name) * Layout::WORD)

    # 書きの番地は a + imm なので、像の見出しへ書く時は番地を a に出す (reg は書く物)
    def img_store(name, reg) = k(Layout::IMG.fetch(name) * Layout::WORD).then { |c| { a: :k, imm: c[:imm], b: reg } }

    # 長い定数 v を b に出す (imm は番号に使うので、足す数は 0)
    def k(v)
      v &= (1 << 64) - 1
      @consts << v unless @consts.include?(v)
      { b: :k, imm: @consts.index(v) }
    end

    def u(op: :add, dst: nil, a: :z, b: :z, imm: 0, mem: :none, val: nil, unit: :none, tag: nil, **seq)
      f = { op: index(OPS, op), dst: dst ? index(REGS, dst) : 0, a: src(a), b: src(b), imm: imm & 0xFFF, mem: index(MEMS, mem), unit: index(UNITS, unit) }
      raise Error, "imm #{imm} does not fit in 12 bits" unless op == :bfx ? imm.between?(0, 4095) : imm.between?(-2048, 2047)
      if val
        f[:val] = index(VALS, val[0])
        f[:vsel] = index(VSELS, val[1])
        f[:vtag] = TAGS.fetch(val[2]) if val[2]
      end
      f[:vtag] = TAGS.fetch(tag) if tag # setx: x に決まった tag と演算の結果
      raise Error, "one way to go: #{seq}" if seq.size > 1
      kind, arg = seq.first
      f[:seq] = index(SEQS, kind || :next)
      case kind
      when nil then nil
      when :done, :ret, :table then f[:cond] = index(CONDS, arg == true ? :always : arg)
      else
        cond, to = arg.is_a?(Array) ? arg : [:always, arg]
        f[:cond] = index(CONDS, cond)
        f[:target] = to
      end
      @code << Insn.new(fields: f, where: caller_locations(1, 1).first.then { |l| "#{File.basename(l.path)}:#{l.lineno}" })
    end

    def index(list, name) = list.index(name) || raise(Error, "no #{name} in #{list.first(4).join(' ')} ...")
    def src(name) = REGS.index(name) || (32 + index(SRCS, name))

    def words
      raise Error, "#{@code.size} microinstructions do not fit in #{DEPTH}" if @code.size > DEPTH
      @code.map do |i|
        i.fields.sum(0) do |name, v|
          v = @labels.fetch(v) { raise Error, "no label #{v} (#{i.where})" } if v.is_a?(Symbol)
          at, width = FIELDS.fetch(name)
          raise Error, "#{name} #{v} is too wide (#{i.where})" if v >= 1 << width
          v << at
        end
      end
    end

    def hex = words.map { |w| format("%018x\n", w) }.join

    # 命令の番号 → 入口。無い命令は罠 __fpga_op_<名前>
    def dispatch = Ops::NAMES.map { |n| @labels[n.to_sym] || @labels.fetch(RESTORE_OPS.key?(n) ? :op_missing_restore : :op_missing) }
    # primitive の番号 → 入口
    def prims(names) = names.map { |n| @labels[n.to_sym] || @labels.fetch(:prim_missing) }

    # 回路が読む package (欄の名前と番号、定数、入口の表)
    def package(prim_names)
      o = +"`timescale 1ns / 1ps\n// tools/fpga/v2/ucode.rb の生成物 (rake fpga:v2:ucode)。手で変えない\npackage rite_v2_ucode_pkg;\n"
      o << "  localparam int UW = #{WIDTH};\n  localparam int UDEPTH = #{DEPTH};\n"
      o << "  typedef struct packed {\n    logic [#{WIDTH - 1}:70] spare;\n"
      FIELDS.sort_by { |_, (at, _)| -at }.each { |n, (_, w)| o << "    logic #{"[#{w - 1}:0] " if w > 1}#{n};\n" }
      o << "  } uop_t;\n"
      { "R" => REGS, "S" => SRCS, "O" => OPS, "V" => VALS, "VS" => VSELS, "M" => MEMS, "Q" => SEQS, "C" => CONDS, "U" => UNITS }.each do |p, list|
        base = p == "S" ? 32 : 0
        width = { "R" => 6, "S" => 6, "O" => 4, "V" => 3, "VS" => 3, "M" => 4, "Q" => 3, "C" => 5, "U" => 4 }[p]
        list.each_with_index { |n, i| o << "  localparam logic [#{width - 1}:0] #{p}_#{n.to_s.upcase} = #{width}'d#{base + i};\n" }
      end
      o << table_function("const_at", 6, 64, @consts.map { |c| format("64'h%016x", c) })
      o << table_function("op_entry", 7, 11, dispatch.map { |e| "11'd#{e}" })
      o << table_function("prim_entry", 6, 11, prims(prim_names).map { |e| "11'd#{e}" })
      fmt = Ops::FORMATS
      kinds = %w[Z B BB BBB BS BSS S W]
      o << table_function("op_format", 7, 3, Ops::NAMES.map { |n| "3'd#{kinds.index(fmt.fetch(n))}" })
      kinds.each_with_index { |kd, i| o << "  localparam logic [2:0] F_#{kd} = 3'd#{i};\n" }
      Ops::EXT.each { |n, e| o << "  localparam logic [7:0] OP_EXT#{e} = 8'd#{Ops::NAMES.index(n)};\n" }
      o << "endpackage\n"
    end

    def table_function(name, in_width, out_width, rows)
      "  function automatic logic [#{out_width - 1}:0] #{name}(input logic [#{in_width - 1}:0] i);\n    unique case (i)\n" +
        rows.each_with_index.map { |r, i| "      #{in_width}'d#{i}: #{name} = #{r};\n" }.join +
        "      default: #{name} = '0;\n    endcase\n  endfunction\n"
    end

    # 番地 → 一番近い手順の名前 (追う時の表示)
    def where(at)
      name, base = @labels.select { |_, v| v <= at }.max_by { |_, v| v }
      "#{name}+#{at - base} (#{@code[at]&.where})"
    end
  end
end
