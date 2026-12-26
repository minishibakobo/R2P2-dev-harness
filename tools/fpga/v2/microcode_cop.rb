# RuboCop の cop (Ruby コード): 注釈 %a{place:microcode} の付いた firmware の関数が、マイクロ命令にできる形か、型が本体と合うか。
# 決まりはここに書かない。生成器 (ugen.rb) に聞くので、生成器が変われば答えも変わる。見るのは書き方だけで、動きが合うかは core_test などが見る
#   bundle exec rake fpga:v2:lint   (.rubocop.yml が fpga/firmware/*.rb だけを見る)
#   bundle exec rubocop --lsp       (エディターが使う。保存する前の中身を調べる)
require "rubocop"
require_relative "image"
require_relative "ucode"

module RuboCop
  module Cop
    module Fpga
      class Microcode < Base
        def on_new_investigation
          source = processed_source.buffer.source
          return unless source.include?("%a{place:")
          parsed = ::Prism.parse(source)
          return unless parsed.success?
          ::FpgaV2::Ugen.problems(File.expand_path(processed_source.file_path), parsed).each do |line, message|
            add_offense(processed_source.buffer.line_range(line), message: message)
          end
        end
      end
    end
  end
end
