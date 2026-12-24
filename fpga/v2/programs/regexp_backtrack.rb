# 後方参照のある pattern は後戻りの道 (bt_match) で走る。戻る回数が増えてもヒープを使わないこと (1 回戻るごとに物を作ると、小さいヒープで足りなくなる)
# C: none (test)
re = Regexp.new("(x+x+)+y\\1")
p re.match("x" * 13)
p re.match("x" * 9 + "y" + "x" * 4)[0]
p ("x" * 10 =~ re), ("ab" + "x" * 5 + "yxx").rindex(re)
p "aXbXcX-aXbXcX".match(/((?:\w)+)-\1/)[1], "abab" =~ /(ab)\1/, "abac".match(/(ab)\1/)
