# 参照 v2 (ref.rb) が使う番号を、名前の定数にする (Ruby コード)。正本は layout.rb、ops.rb、image.rb、ops.tsv で、ここは写しを持たない。
#
# - Op::MOVE 命令の番号、Prim::LD32 特権の primitive の番号 (__fpga_ld32)、Tt::PROC 物の型、At::EXC mrb_state の欄の番地 (バイト)
# - ref.rb は Spinel (AOT compiler) でも compile する (ref_native.rb)。Spinel は const_set で作る定数と、
#   compile の時に決まらない表を扱えないので、同じ値を literal で書いた Ruby のソースを spinel_source が作る
require "prism"
require_relative "layout"
require_relative "ops"
require_relative "image"

module FpgaV2
  module Op
    Ops::NAMES.each_with_index { |name, k| const_set(name, k) }
  end

  module Prim
    Image::PRIMS.each_with_index { |name, k| const_set(name.delete_prefix("__fpga_").upcase, k) }
  end

  module Tt
    Layout::TT.each { |name, k| const_set(name, k) }
  end

  module At
    Layout::IMG.each { |name, k| const_set(name.upcase, k * Layout::WORD) }
  end

  # R2 (計画 S6 §3.4): 命令を終えた時に arena を ai へ戻す命令。ops.tsv (vm.c から生成) の restore の時点が case で、
  # CASE の本文に restore の行があるもの。goto の先が別の命令の本文の restore なら数える (BLOCK / METHOD は L_MAKE_LAMBDA)。
  # RETURN 系と、戻りや送りや例外へ飛ぶ所は ret と巻き戻しの中で戻す。ADD の restore は文字列の枝 (mrb_str_plus) だけで、
  # ref は String#+ を送り R3 で戻すので数えない。CALL の restore は vm_call_proc が C の関数から戻る枝 (VM_RETURN_C、RETURN と同じ ret の中) だけ。{名前 => true}
  RESTORE_OPS = File.readlines(File.expand_path("../../../fpga/v2/inventory/ops.tsv", __dir__), chomp: true, encoding: "UTF-8")
                    .reject { |l| l.start_with?("#") }.map { |l| l.split("\t", -1) }
                    .select { |r| r[7].to_s.split.include?("case") && r[3].split.any? { |x| !x.include?("@") || (x.start_with?("L_") && !x.match?(/\AL_(OP_\w+_BODY|OP_RETURN|RETURN|CHECKPOINT|SENDB|RAISE)/)) } }
                    .map(&:first).reject { |n| n.start_with?("RET", "EXT") || n == "BREAK" || n == "ADD" || n == "CALL" }.to_h { |n| [n, true] }.freeze

  module RefConsts
    module_function

    # Spinel に渡すソース: 上の定数と、Layout の数の定数と、image.rb の sym_hash / program_rows (本文をそのまま取り出す)
    def spinel_source
      out = +"# tools/fpga/v2/ref_consts.rb が作る。手で直さない\nmodule FpgaV2\n"
      { "Layout" => Layout, "Op" => Op, "Prim" => Prim, "Tt" => Tt, "At" => At }.each do |name, mod|
        out << "  module #{name}\n"
        mod.constants(false).sort.each { |c| (v = mod.const_get(c)).is_a?(Integer) && out << "    #{c} = #{v}\n" }
        out << "  end\n"
      end
      out << "  RESTORE_OPS = #{RESTORE_OPS.inspect}.freeze\n"
      out << "  class Image\n    MEM_SIZE = #{Image::MEM_SIZE}\n    PRIMS = #{Image::PRIMS.inspect}.freeze\n"
      %i[sym_hash program_rows].each { |m| out << "    #{image_def(m)}\n" }
      out << "  end\nend\n"
    end

    # image.rb の def self.<name> の本文 (Prism の木から)
    def image_def(name)
      todo = [Prism.parse_file(File.expand_path("image.rb", __dir__)).value]
      while (n = todo.shift)
        return n.slice if n.is_a?(Prism::DefNode) && n.name == name && n.receiver

        todo.concat(n.compact_child_nodes)
      end
      raise Image::Error, "image.rb has no def self.#{name}"
    end
  end
end
