# R2P2 の shell と端末として話す。
# 行エディタは起動時に端末へ \e[6n と \e[5n を問い合わせ、返事が来るまで打鍵を捨てる。返事をしないと、
# 送った command 行が黙って消え、prompt だけが返る。
module Term
  REPLIES = { "\e[6n" => "\e[1;1R", "\e[5n" => "\e[0n" }.freeze
  SHELL_BANNER = "Starting shell"
  SHELL_PROMPT = "$>"
  ESCAPES = /\e\[[0-9;?]*[A-Za-z]/

  # buf にある問い合わせの全部に答え、buf から消す。答えた数を返す
  def self.answer(sp, buf)
    sent = 0
    REPLIES.each do |query, reply|
      while buf.sub!(query, "")
        sp.write(reply)
        sent += 1
      end
    end
    sent
  end

  # shell を起こし、"$>" が出るまで問い合わせに答える。
  #
  # reset した ESP32 は、banner までは自分で出すが、prompt は改行を送るまで出さない。banner を見たらすぐ送る。
  # 開いても reset しない Pico 2 W には banner が無いので、静かになったら送る。
  # "$>" は ESP-IDF の boot log の雑音にも出るので、改行を送った後に届いた分だけを見る。
  #
  # limit: DualKey は、起動の途中で WiFi の設定を探し、banner まで 20〜25 秒かかる
  def self.settle(sp, quiet: 0.5, limit: 40.0)
    pending = +""
    seen    = +""
    post    = +""
    nudged  = false
    t0 = last = Time.now
    while Time.now - t0 < limit
      c = sp.read
      if c && !c.empty?
        seen << c
        pending << c
        post << c if nudged
        answer(sp, pending)
        last = Time.now
      end
      if !nudged && (seen.include?(SHELL_BANNER) || Time.now - last > quiet)
        sp.write("\r\n")
        nudged = true
      end
      break if post.include?(SHELL_PROMPT)

      sleep 0.05
    end
    pending
  end

  # seconds の間、問い合わせに答えながら読み、装飾を除いた文字を block に渡す
  def self.capture(sp, seconds)
    t0 = Time.now
    while Time.now - t0 < seconds
      chunk = sp.read
      if chunk && !chunk.empty?
        answer(sp, chunk)
        yield chunk.gsub(ESCAPES, "")
      end
      sleep 0.05
    end
  end
end
