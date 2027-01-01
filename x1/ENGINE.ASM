; ENGINE.ASM - 曲データ（.X21 の書き込み列）の演奏
;
; 使う側で用意するもの（256の倍数の番地）：
;   SH_OPM1   OPM#1 の影（256バイト。$19 の AMD は $02 の場所に控える）。続けて SH_OPM2（OPM#2 の影）
;   SH_PSG    PSG の影（16バイト）
;   PCM_VALID スロットごとの「受け取り済み」（64バイト）。PCM_VALID+$40 に PCM_ADRT（スロットの EMM のアドレス、64×2）
;   CP_VALID  位置合わせの印ごとの「残した」（256バイト）
;   ENG_ISRSTK ティック割込み専用のスタックの一番上（128バイトほど使う）
;   ENG_RFLAG レジスタごとの印（256の倍数の番地、256バイト。ENG_INITFLAG が作る）
;
; 窓：ふだんはメインRAM（OS を呼べるように）。ティック割込みは入口で曲データのバンクに切り替え、出口で ENG_WIN に戻す。
; 窓を変えるときは ENG_WINSET を使う（変数を書いてから切り替える）。

PCM_ADRT    EQU PCM_VALID+40H

; ---- 200Hz ティック割込み ----
; 最初に RETI を済ませて CTC の「受け付け中」を外し、割込みを許可して、PCM が割り込めるようにする。
; 処理が1ティックを越えると、次のティック割込みが入れ子で入ってくる。入れ子のほうは時刻と残りのティック数（ENG_PEND）を
; 数えるだけで戻り、外側の処理があとでまとめて進める。
; 割込みを止めるのは、受け付けから RETI の終わりまでの約54クロック（前は CTC ch2 のカウントを控えるまで
; 約170クロック止めていて、PCM を3つ鳴らすと、12.5kHz（320クロックごと）でもほぼ1ティックに1回、PCM の割込みを
; 取りこぼしていた）
ENG_TICK:
        CALL ENG_RETI
        PUSH AF
        ; PC から受け取っている間（ENG_RXING）は、時刻だけ進めてすぐ戻る。演奏は止めてあるので、ほかに要る処理はない。
        ; 受け取りの頭（始まりの印を探す所など）は1バイトに約245クロックかかり、125000bps の1バイト（320クロック）との差が
        ; 小さい。そこへふだんのティック割込み（約600クロック）が入ると、SIO の受け取り口（3バイト）があふれていた
        ; （エミュレータのテスト Receive125k_NoOverrun で、コードの位置がずれたときに出た）
        LD A,(ENG_RXING)
        OR A
        JP NZ,ENG_TICK_RX
        ; 前のティック割込みの処理中に、次のティック割込みが入ってきたら、時刻と残りのティック数を数えるだけで戻る
        LD A,(ENG_INISR)
        OR A
        JP NZ,ENG_TICK_NEST
        INC A
        LD (ENG_INISR),A    ; 1：処理中（遅れはまだ測っていない）
        ; 負荷の表示の INT のために、入ったときの CTC ch2 のカウントを控える（割込みは許してあるので、待っていた PCM の割込みが
        ; 先に入った分も遅れに数える）
        LD A,IO_CTC2/256
        IN A,(IO_CTC2 AND 0FFH)
        LD (ENG_TCNT),A
        POP AF
        ; 専用のスタックに切り替える（LSX-Dodgers の割込みの中に入れ子になったとき、その小さなスタックをあふれさせないように）
        LD (ENG_ISRSP),SP
        LD SP,ENG_ISRSTK
        PUSH AF
        PUSH BC
        PUSH DE
        PUSH HL
        LD A,(ENG_TCNT)     ; 負荷の表示：入るまでの遅れ（割込みを許したまま）
        LD B,A
        CALL ENG_ITIME
        ; 測っている間に入れ子のティック割込みが入っていたら、その分をあとから測る（順番を守るため。ENG_TICK_NEST）
        LD HL,ENG_INISR
        DI
        LD A,(ENG_TDEFER)
        OR A
        JR NZ,ENG_TICK_02
        LD (HL),2           ; 2：遅れを測った（ふだんはこちら。割込みを止めるのは約50クロック）
        EI
        NOP                 ; EI の次の命令が終わるまで割込みは入らないので、短い命令を置く
        JR ENG_TICK_03
ENG_TICK_02:
        XOR A
        LD (ENG_TDEFER),A
        LD A,(ENG_TCNT2)
        LD B,A
        CALL ENG_ITIME
        LD A,2
        LD (ENG_INISR),A    ; 2：遅れを測った
        EI
ENG_TICK_03:
        CALL ENG_PMEAS
        CALL PX_RTICK
        LD HL,(ENG_CLOCK)
        INC HL
        LD (ENG_CLOCK),HL
        CALL ENG_TLDEC
ENG_TICK_01:
        LD A,(ENG_STATE)
        OR A
        JR Z,ENG_TICK_9
        LD HL,ENG_PEND
        INC (HL)
ENG_TICK_1:
        LD A,(ENG_STATE)
        OR A
        JR Z,ENG_TICK_9
        CP 2                ; 2：曲を始めるところ（X_PLAY が最初のティックを処理している）。数えるだけで、あとで進める
        JR Z,ENG_TICK_9
        LD HL,ENG_PEND
        LD A,(HL)
        OR A
        JR Z,ENG_TICK_9
        DEC (HL)
        CALL ENG_STEP
        LD A,(ENG_FDON)     ; フェードアウト
        OR A
        CALL NZ,FD_TICK
        LD A,(ENG_PEND)     ; まだ進めるティックがあれば、その間に過ぎた分を数えてから（1つ目の分は入口で数えてある）
        OR A
        JR Z,ENG_TICK_9
        CALL ENG_TLDEC
        JR ENG_TICK_1
ENG_TICK_9:
        POP HL
        POP DE
        POP BC
        DI                  ; 処理中の印を下ろしてから元のスタックに戻すまで、入れ子のティック割込みを入れない
        XOR A
        LD (ENG_INISR),A
        POP AF
        LD SP,(ENG_ISRSP)
        EI
        RET                 ; RETI はもう済んでいる
ENG_TICK_NEST:              ; 入れ子のティック割込み（A は ENG_INISR）。入口で RETI を済ませてあるので、割込みは許したまま
        PUSH BC
        PUSH HL
        LD BC,IO_CTC2
        IN B,(C)            ; 今のカウント
        CP 2
        JR Z,ENG_TICK_N0
        LD A,B              ; 外側がまだ遅れを測っていない：外側が測ったあとで測る
        LD (ENG_TCNT2),A
        LD A,1
        LD (ENG_TDEFER),A
        JR ENG_TICK_N00
ENG_TICK_N0:
        CALL ENG_ITIME
ENG_TICK_N00:
        LD HL,(ENG_CLOCK)
        INC HL
        LD (ENG_CLOCK),HL
        LD A,(ENG_STATE)
        OR A
        JR Z,ENG_TICK_N1
        LD HL,ENG_PEND      ; 外側の処理が、あとでこの分も進める
        INC (HL)
        LD A,(HL)           ; 負荷の表示：待たせているティック数の最大
        LD HL,ENG_LAGMAX
        CP (HL)
        JR C,ENG_TICK_N1
        LD (HL),A
ENG_TICK_N1:
        POP HL
        POP BC
        POP AF
        RET                 ; RETI はもう済んでいる
ENG_RETI:
        EI
        RETI
ENG_TICK_RX:
        LD (ENG_ISKIP),A    ; 受け取りのあと最初のティック割込みでは、負荷の表示の遅れを測らない（前の時刻が古いため）
        PUSH HL
        LD HL,(ENG_CLOCK)
        INC HL
        LD (ENG_CLOCK),HL
        POP HL
        POP AF
        RET                 ; RETI はもう済んでいる

; PCM を長さの分だけ鳴らしたら止める。前に数えてから経ったティック数（入れ子のティック割込みの分も）だけ数える
; （前はこの外側の処理1回につき1つだけ数えていたので、入れ子になると音が1ティック長く鳴り、波形の後ろ
; （0 で消してある GRAM）を読んで「ブツ」と鳴った。取りこぼした分を進めるようにして表に出た）。
; たまったティックを処理する間も1ティックごとに呼ぶ（ENG_TICK_1。外側の処理が何ティックも続くと、その間止められないため）
ENG_TLDEC:
        LD A,(ENG_TLCLK)
        LD B,A
        LD A,(ENG_CLOCK)    ; 入れ子のティック割込みが書き換えるので、下位の1バイトだけ読む
        LD (ENG_TLCLK),A
        SUB B
        RET Z
        LD B,A
        CP 8                ; ふだんは1〜数ティック。PC から受け取ったあとは最大 255 になる（その間は ENG_CLOCK だけが進む）：
        JR C,ENG_TICK_0L    ; 何も鳴っていなければ数えない（255回まわると約6ms かかり、次のデータの頭がそこに当たると、前置きの
        LD HL,(ENG_TLEFT)   ; 分を超えて SIO があふれ、一括送信でまれに1つ取りこぼしていた）
        LD A,H
        OR L
        LD HL,(ENG_TLEFT2)
        OR H
        OR L
        RET Z
ENG_TICK_0L:
        PUSH BC
        LD HL,(ENG_TLEFT)   ; 試聴・曲の PCM1
        LD A,H
        OR L
        JR Z,ENG_TICK_0
        DEC HL
        LD (ENG_TLEFT),HL
        LD A,H
        OR L
        CALL Z,ENG_PCMSTOP
ENG_TICK_0:
        LD HL,(ENG_TLEFT2)  ; 2ch目の PCM：長さの分だけ鳴らしたら止める（GRAM では波形の後ろが次のスロットなので）
        LD A,H
        OR L
        JR Z,ENG_TICK_0E
        DEC HL
        LD (ENG_TLEFT2),HL
        LD A,H
        OR L
        CALL Z,ENG_P2STOPA
        LD HL,(ENG_TLEFT2B) ; 2ch目の2つ目の音も、長さの分で止める
        LD A,H
        OR L
        JR Z,ENG_TICK_0E
        DEC HL
        LD (ENG_TLEFT2B),HL
        LD A,H
        OR L
        CALL Z,ENG_P2STOPB
ENG_TICK_0E:
        POP BC
        DJNZ ENG_TICK_0L
        RET

; ---- PCM の割込みの取りこぼしを測る----
; ティック割込みのたびに（入れ子のときは除く）、2ch目の A が鳴っている間の「CTC ch2 のカウント（64μs ごとに1つ減る）」と
; 「裏の DE（A の次に読む GRAM の番地。PCM の割込み1回で1つ進む）」の進みを足していく。取りこぼしがなければ、
; 進みはカウント × 16 ÷ CTC ch0 の定数（15.625kHz ならカウントと同じ）。1ch目と2ch目は同じ割込みなので、
; 2ch目で測れば1ch目の取りこぼしも分かる。PCM の割込みには何も足さない（重くしないため）。
; 割込みを止めるのは、カウントと裏の DE を読む間だけ（約50クロック。前は PX_MARK と PX_FLAGS を読むまで
; 止めていて約110クロック。この2つは PCM の割込みが書き換えないので、許したまま読んでよい）。A, BC, DE, HL を壊す
ENG_PMEAS:
        LD HL,ENG_PMPH      ; 2ティックに1回（測りと進める処理で毎ティック約800クロックかかっていたため。
        INC (HL)            ; 間が2ティック（約156カウント）でも、200 カウントまでは測れる）
        BIT 0,(HL)
        RET NZ
        LD HL,ENG_SKNEW     ; 前に測ってから鳴らし始めた音（取りこぼした分を進めない。途中からなので、取りこぼした数が違う）
        LD A,(HL)
        LD (HL),0
        LD (ENG_SKNEWX),A
        LD HL,ENG_PWN       ; 約1秒（100回 ＝ 200ティック）ごとに区切る（1行目の下の MAX(1s)）
        INC (HL)
        LD A,(HL)
        CP 100
        CALL NC,ENG_PWEND
        LD BC,IO_CTC2
        DI
        IN B,(C)            ; 今のカウント
        EXX
        PUSH DE             ; 裏の DE
        EXX
        EI
        POP DE
        LD HL,PX_MARK       ; A を鳴らし始めた・B を A に移した印
        LD C,(HL)
        LD (HL),0
        LD A,(PX_FLAGS)
        AND 2
        JP Z,ENG_PMEAS_OFF  ; A が鳴っていない
        LD A,C
        OR A
        JP NZ,ENG_PMEAS_RX  ; 番地が飛んだ：今の所から測り直す
        LD A,(ENG_PMOK)
        OR A
        JP Z,ENG_PMEAS_RX
        LD A,(ENG_CLOCK)    ; 前に測ってから 4 ティック以上（約 312 カウント）経っていたら測らない（ティックの処理が
        LD HL,ENG_PMCLK     ; たまって測るのが遅れると、カウントが一回りして（256）ほとんど経っていないように見え、
        SUB (HL)            ; 取りこぼしが大きく負に出ていた。下位の1バイトだけ読む）
        CP 4
        JP NC,ENG_PMEAS_RX
        LD A,(ENG_PMCNT)    ; 経ったカウント（256 で一回り）
        SUB B
        CP 200              ; ティック割込みがいくつも待たされたときは数えない
        JP NC,ENG_PMEAS_RX
        LD C,A
        PUSH DE
        LD HL,(ENG_PMDE)    ; 進んだ数
        EX DE,HL
        OR A
        SBC HL,DE
        POP DE
        LD A,H
        OR A
        JP NZ,ENG_PMEAS_RX
        LD A,L
        LD (ENG_SKD),A      ; 取りこぼした分を進める（ENG_SKIP）ための、進んだ数と経ったカウント
        LD A,C
        LD (ENG_SKC),A
        ; 区切りの中の分に 16 ビットで足す（全体の分には区切りの終わりにまとめて足す。ENG_PWEND。前は毎ティック
        ; 全体と区切りの両方に 24 ビットで足していて、約260クロックかかっていた）
        PUSH DE
        LD E,L
        LD D,0
        LD HL,(ENG_PWS)
        ADD HL,DE
        LD (ENG_PWS),HL
        LD E,C
        LD HL,(ENG_PWT)
        ADD HL,DE
        LD (ENG_PWT),HL
        POP DE
        CALL ENG_PMEAS_REF
        JP ENG_SKIP
ENG_PMEAS_RX:
        LD HL,0             ; 測り直すときは、取りこぼしの端数も0に
        LD (ENG_SKX),HL
ENG_PMEAS_REF:
        LD A,(ENG_CLOCK)
        LD (ENG_PMCLK),A
        LD (ENG_PMDE),DE
        LD A,B
        LD (ENG_PMCNT),A
        LD A,(PX_RATE)
        LD (ENG_PMRATE),A
        LD A,1
        LD (ENG_PMOK),A
        RET
; ---- 取りこぼした分だけ読む位置を進める----
; PCM の割込みを取りこぼすと、その分だけ波形がゆっくり出て音程が下がる。2ch目の A の読む位置の進み（ENG_SKD）と、そのあいだの
; 時間（CTC ch2 のカウント ENG_SKC）から取りこぼした数を出し、鳴っている音（1ch目、2ch目の A・B）の読む位置を同じだけ進める
; （どの音も同じ割込みで鳴らすので、取りこぼす数は同じ）。端数は ENG_SKX に（1/定数 サンプル単位で）持ち越す：
;   ENG_SKX ＋＝ カウント × 16 − 進んだ数 × CTC ch0 の定数、ENG_SKX が定数以上なら、定数ごとに1つ進める。
; 1ch目は EMM の番地を読めないので、EMM を空読みして進める。割込みを止めるのは、裏のレジスタに足す間だけ
; （長く止めると、それでまた取りこぼすため）。2ch目の A が鳴っていない間は測れないので進めない（割込みが軽く、ほぼ取りこぼさない）。
; 飛ばしたところは、波形が少しだけつながらない（取りこぼしが多いとザラつく）
ENG_SKIP:
        ; 進んだ数 × 定数 → DE。周波数ごとに決まった足し算で出す（前の8回まわす掛け算は、この処理全体で
        ; 毎ティック約900クロックかかり、曲の頭の重い所でティックの処理が遅れた）
        LD A,(ENG_SKD)
        LD L,A
        LD H,0
        LD D,H
        LD E,L              ; DE = 進んだ数
        ADD HL,HL
        ADD HL,HL           ; HL = × 4
        LD A,(PX_RATE)
        AND 3
        JR Z,ENG_SKIP_16
        DEC A
        JR Z,ENG_SKIP_20
        DEC A
        JR Z,ENG_SKIP_25
        ADD HL,HL           ; 31 ＝ 32 − 1
        ADD HL,HL
        ADD HL,HL
        OR A
        SBC HL,DE
        JR ENG_SKIP_M
ENG_SKIP_16:
        ADD HL,HL
        ADD HL,HL
        JR ENG_SKIP_M
ENG_SKIP_20:
        LD B,H              ; 20 ＝ 16 ＋ 4
        LD C,L
        ADD HL,HL
        ADD HL,HL
        ADD HL,BC
        JR ENG_SKIP_M
ENG_SKIP_25:
        ADD HL,HL           ; 25 ＝ 16 ＋ 8 ＋ 1
        LD B,H
        LD C,L
        ADD HL,HL
        ADD HL,BC
        ADD HL,DE
ENG_SKIP_M:
        EX DE,HL
        LD A,(ENG_SKC)      ; カウント × 16
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        OR A
        SBC HL,DE
        LD DE,(ENG_SKX)
        ADD HL,DE           ; HL = 端数（符号付き）
        BIT 7,H
        JR Z,ENG_SKIP_4A
        LD (ENG_SKX),HL     ; 負（取りこぼしていない）：持ち越すだけ
        RET
ENG_SKIP_4A:
        LD A,(PX_RATE)      ; 33 × 定数 → BC、定数 → A（ENG_SKT）
        AND 3
        ADD A,A
        ADD A,A
        LD DE,ENG_SKT
        ADD A,E
        LD E,A
        JR NC,ENG_SKIP_4B
        INC D
ENG_SKIP_4B:
        EX DE,HL
        LD C,(HL)
        INC HL
        LD B,(HL)
        INC HL
        LD A,(HL)
        EX DE,HL            ; HL = 端数
        PUSH HL             ; 33 サンプル分以上たまったら、測り違い（ありえないほど多い）とみて進めず、端数も0に
        AND A
        SBC HL,BC
        POP HL
        JR NC,ENG_SKIP_ERR
        LD E,A
        LD D,0              ; DE = 定数
        LD B,0              ; B = 進める数。1回（2ティック）で ENG_SKSTEP まで、残りは ENG_SKX に持ち越して次に進める
ENG_SKIP_5:                 ; （一度に大きく飛ばすと、波形が大きくつながらず「ブツ」と鳴るため）
        LD A,B
        CP ENG_SKSTEP
        JR NC,ENG_SKIP_7
        OR A
        SBC HL,DE
        JR C,ENG_SKIP_6
        INC B
        JR ENG_SKIP_5
ENG_SKIP_6:
        ADD HL,DE
ENG_SKIP_7:
        LD (ENG_SKX),HL
        LD A,B
        OR A
        RET Z
        LD (ENG_SKN),A
        LD HL,(ENG_PMDE)    ; 次の「進んだ数」に、進めた分を入れない
        ADD A,L
        LD L,A
        JR NC,ENG_SKIP_9
        INC H
ENG_SKIP_9:
        LD (ENG_PMDE),HL
        LD HL,ENG_SKTOT     ; 進めた数（調べ用）
        INC (HL)
        JR NZ,ENG_SKIP_9A
        INC HL
        INC (HL)
ENG_SKIP_9A:
        ; 鳴っている音は、ティックの処理の中でしか変わらない（PCM の割込みは変えない）ので、割込みを止めずに調べる。
        ; 割込みを止めるのは、裏のレジスタに足す間（約40クロック）だけ（長く止めると、それでまた取りこぼすため）
        LD A,(ENG_SKNEWX)   ; 前に測ってから鳴らし始めた音は進めない
        CPL
        LD HL,PX_FLAGS
        AND (HL)
        LD C,A              ; C = 進める音
        LD A,(ENG_SKN)
        LD B,A              ; B = 進める数
        BIT 1,C             ; 2ch目の A（裏の DE）
        JR Z,ENG_SKIP_10
        DI
        EXX
        ADD A,E
        LD E,A
        JR NC,ENG_SKIP_9B
        INC D
ENG_SKIP_9B:
        EXX
        EI
ENG_SKIP_10:
        BIT 2,C             ; 2ch目の B（裏の HL）
        JR Z,ENG_SKIP_11
        LD A,B
        DI
        EXX
        ADD A,L
        LD L,A
        JR NC,ENG_SKIP_10B
        INC H
ENG_SKIP_10B:
        EXX
        EI
ENG_SKIP_11:
        BIT 0,C             ; 1ch目：EMM を空読みして進める。EMM は読むたびに番地が進むので、PCM の割込みの読み出しと
        RET Z               ; 入れ違っても同じ（1回の IN で済むので、割込みを止めなくてよい）
        LD E,B
        LD BC,IO_EMM_D
ENG_SKIP_12:
        IN A,(C)
        DEC E
        JR NZ,ENG_SKIP_12
        RET
ENG_SKIP_ERR:
        LD HL,0
        LD (ENG_SKX),HL
        RET
ENG_PMEAS_OFF:
        XOR A
        LD (ENG_PMOK),A
        RET

; 区切りの終わり：2ch目の A が鳴っていたのが 1024 カウント（約65ms）以上なら、その区切りの分を ENG_PLT・ENG_PLS に写して
; ENG_PLSEQ を進める（画面が割合を出し、いちばん大きいものを覚える）。区切りの分を全体の分（ENG_PMT・ENG_PMS）に足し、
; 区切りの分は0に戻す（全体の分は区切りごとに増えるので、PCMLOST は約1秒ごとに変わる。HL = ENG_PWN。A, DE, HL を壊す）
ENG_PWEND:
        LD (HL),0
        LD HL,(ENG_PWT)
        LD A,H
        CP 4
        JR C,ENG_PWEND_2
        LD (ENG_PLT),HL
        XOR A
        LD (ENG_PLT+2),A
        LD HL,(ENG_PWS)
        LD (ENG_PLS),HL
        LD (ENG_PLS+2),A
        LD HL,ENG_PLSEQ
        INC (HL)
ENG_PWEND_2:
        LD A,(ENG_PMT+2)    ; あふれないように、約17分で数えるのを止める
        CP 0F0H
        JR NC,ENG_PWEND_3
        LD DE,(ENG_PWT)
        LD HL,ENG_PMT
        CALL ENG_ADD16
        LD DE,(ENG_PWS)
        LD HL,ENG_PMS
        CALL ENG_ADD16
ENG_PWEND_3:
        LD HL,0
        LD (ENG_PWT),HL
        LD (ENG_PWS),HL
        RET

; (HL) の3バイトに DE を足す（A, HL を壊す）
ENG_ADD16:
        LD A,(HL)
        ADD A,E
        LD (HL),A
        INC HL
        LD A,(HL)
        ADC A,D
        LD (HL),A
        INC HL
        LD A,(HL)
        ADC A,0
        LD (HL),A
        RET

; 負荷の表示：ティック割込みに入るのが、割込みが起きてからどれだけ遅れたかを測る
; CTC ch2 を 64μs ごとに減る時計（256 で一回り）として使う。ティック割込みは 78 カウントごとに起きるので、
; 前に入ってからのカウント数 − 78 を足していくと、入るまでの遅れになる（0 より小さくはしない）。
; 遅れが 78 以上なら、その間に起きたティック割込みは CTC が1回分しか待たせておけないので消えている
; （B = 入ったときのカウント。A, HL を壊す）
ENG_ITIME:
        LD HL,ENG_CTCLAST
        LD A,(ENG_ISKIP)
        OR A
        JR Z,ENG_ITIME_0
        XOR A               ; 受け取りのあと最初：今のカウントを控えるだけ
        LD (ENG_ISKIP),A
        LD (HL),B
        INC HL
        LD (HL),A           ; ENG_ILATE
        RET
ENG_ITIME_0:
        LD A,(HL)
        LD (HL),B
        SUB B               ; 前に入ってからのカウント数
        INC HL              ; ENG_ILATE
        ADD A,(HL)
        JR C,ENG_ITIME_1    ; 256 以上（下の SUB 78 で正しい値になる）
        CP 78
        JR NC,ENG_ITIME_1
        XOR A
        JR ENG_ITIME_2
ENG_ITIME_1:
        SUB 78
ENG_ITIME_2:
        INC HL              ; ENG_IMAX
        CP (HL)
        JR C,ENG_ITIME_3
        LD (HL),A
ENG_ITIME_3:
        CP 78
        JR C,ENG_ITIME_4
        SUB 78              ; ティックが1つ消えた
        INC HL              ; ENG_ILOST（255 で止める）
        INC (HL)
        JR NZ,ENG_ITIME_3B
        DEC (HL)
ENG_ITIME_3B:
        DEC HL
        JR ENG_ITIME_3
ENG_ITIME_4:
        DEC HL
        LD (HL),A           ; ENG_ILATE
        RET


; ---- 1ティック分進める ----
ENG_STEP:
        LD A,(ENG_END)
        OR A
        RET NZ
        LD A,(ENG_TICKS)    ; 2048 ティックごとに印を残す
        OR A
        JR NZ,ENG_STEP_0
        LD A,(ENG_TICKS+1)
        AND 7
        CALL Z,ENG_CPSAVE
ENG_STEP_0:
        LD A,(ENG_WAIT)
        OR A
        JR Z,ENG_STEP_1
        DEC A
        LD (ENG_WAIT),A
        JR ENG_STEP_T
ENG_STEP_1:
        LD A,(ENG_BANK)     ; 窓を曲データのバンクにして、直接読む（ティックの終わりで ENG_WIN に戻す）
        LD BC,IO_BANK
        OUT (C),A
        LD HL,(ENG_PTR)
; 命令を1つずつ処理する。よく出る $80〜$82 は、ふつうのレジスタなら影に書いて音源に書くだけの速い道を通る
; （実機で書き込みの多いティックが重く、テンポが揺れたため。エミュレータで1回あたり約500→約190クロック）
ENG_CMD:
        LD A,(HL)
        INC HL
        ADD A,A             ; CY = bit7（命令）、A = 命令 × 2
        JR NC,ENG_CMD_W
        JR Z,ENG_CMD_O1     ; $80
        CP 02H
        JR Z,ENG_CMD_O2     ; $81
        CP 04H
        JP Z,ENG_CMD_P      ; $82
        SCF                 ; 元の命令に戻す（bit7 を立てて右へ）
        RRA
        JP ENG_CMD_X
ENG_CMD_W:
        RRA                 ; $00〜$7F：このティックはここまで（さらに A ティック待つ）
        LD (ENG_WAIT),A
        LD (ENG_PTR),HL
        CALL ENG_WINBACK
ENG_STEP_T:
        LD HL,ENG_TICKS
        INC (HL)
        RET NZ
        INC HL
        INC (HL)
        RET NZ
        INC HL
        INC (HL)
        RET

; $80：OPM#1（E = レジスタ、D = 値）
ENG_CMD_O1:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD B,ENG_RFLAG/256  ; キーオン・$19・TL は特別
        LD C,E
        LD A,(BC)
        OR A
        JR NZ,ENG_CMD_S1
ENG_CMD_F1:
        LD B,SH_OPM1/256    ; 影
        LD A,D
        LD (BC),A
        LD BC,IO_OPM1-1     ; アドレス、ビジー待ち、データ
        OUT (C),E
        INC C
ENG_CMD_B1:
        DB 0EDH,70H         ; IN F,(C)：bit7 がビジー
        JP M,ENG_CMD_B1
        OUT (C),D
        JP ENG_CMD
ENG_CMD_S1:
        DEC A
        JR NZ,ENG_CMD_S1B
        LD A,D              ; $08：キーオン／オフを ch ごとに控える（画面の表示用）
        AND 07H
        CALL ENG_KONSET
        JR ENG_CMD_F1
ENG_CMD_S1B:
        DEC A
        JR NZ,ENG_CMD_S1C
        BIT 7,D             ; $19：AMD（bit7 が 0）は影の $02 の場所に控える
        JR NZ,ENG_CMD_F1
        LD C,02H
        JR ENG_CMD_F1
ENG_CMD_S1C:
        DEC A
        JP NZ,ENG_CMD_S1D
        LD A,(ENG_FADE)     ; TL：OPM#1 にミュート中の ch がなく、フェードアウト中でもなければ、ふつうに
        LD B,A
        LD A,(ENG_MUTEFM)
        OR B
        JR Z,ENG_CMD_F1
ENG_CMD_G1:
        LD A,E              ; ENG_W1 は D = レジスタ、E = 値
        LD E,D
        LD D,A
        PUSH HL
        CALL ENG_W1
        POP HL
        JP ENG_CMD

; ENG_KON の A 番目に、キーオンの値（D の bit3〜6）を書く（BC は C = $08 に戻す。HL は保つ）
ENG_KONSET:
        PUSH HL
        LD HL,ENG_KON
        ADD A,L
        LD L,A
        JR NC,ENG_KONSET_1
        INC H
ENG_KONSET_1:
        LD A,D
        AND 78H
        LD (HL),A
        POP HL
        LD C,08H
        RET

; $81：OPM#2
ENG_CMD_O2:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD B,ENG_RFLAG/256
        LD C,E
        LD A,(BC)
        OR A
        JR NZ,ENG_CMD_S2
ENG_CMD_F2:
        LD B,SH_OPM2/256
        LD A,D
        LD (BC),A
        LD BC,IO_OPM2-1
        OUT (C),E
        INC C
ENG_CMD_B2:
        DB 0EDH,70H
        JP M,ENG_CMD_B2
        OUT (C),D
        JP ENG_CMD
ENG_CMD_S2:
        DEC A
        JR NZ,ENG_CMD_S2B
        LD A,D
        AND 07H
        ADD A,8             ; OPM#2 の ch は 8〜15
        CALL ENG_KONSET
        JR ENG_CMD_F2
ENG_CMD_S2B:
        DEC A
        JR NZ,ENG_CMD_S2C
        BIT 7,D
        JR NZ,ENG_CMD_F2
        LD C,02H
        JR ENG_CMD_F2
ENG_CMD_S2C:
        DEC A
        JP NZ,ENG_CMD_S2D
        LD A,(ENG_FADE)
        LD B,A
        LD A,(ENG_MUTEFM+1)
        OR B
        JR Z,ENG_CMD_F2
ENG_CMD_G2:
        LD A,E
        LD E,D
        LD D,A
        PUSH HL
        CALL ENG_W2
        POP HL
        JP ENG_CMD

; $82：PSG（ミュート中の ch があるときと、フェードアウト中は ENG_WP で）
ENG_CMD_P:
        LD A,(HL)
        AND 0FH
        LD E,A
        INC HL
        LD D,(HL)
        INC HL
        LD A,(ENG_FADE)
        LD B,A
        LD A,(ENG_MUTESSG)
        OR B
        JR NZ,ENG_CMD_GP
        LD B,SH_PSG/256
        LD C,E
        LD A,D
        LD (BC),A
        LD BC,IO_PSGR
        OUT (C),E
        LD B,IO_PSGD/256
        OUT (C),D
        JP ENG_CMD
ENG_CMD_GP:
        LD A,E
        LD E,D
        LD D,A
        PUSH HL
        CALL ENG_WP
        POP HL
        JP ENG_CMD

ENG_CMD_S1D:
        LD A,(ENG_FADE)     ; $20〜$27（ALG）：フェードアウト中は、キャリアが変わるかもしれないので TL も書き直す
        OR A
        JP Z,ENG_CMD_F1
        LD A,E
        LD E,D
        LD D,A
        PUSH HL
        CALL ENG_W1
        LD A,D
        AND 7
ENG_CMD_S1E:
        CALL FD_CH
        POP HL
        JP ENG_CMD

ENG_CMD_S2D:
        LD A,(ENG_FADE)
        OR A
        JP Z,ENG_CMD_F2
        LD A,E
        LD E,D
        LD D,A
        PUSH HL
        CALL ENG_W2
        LD A,D
        AND 7
        OR 8
        JR ENG_CMD_S1E

; $83〜（PCM を鳴らし始める $83・$85・$96 は「ノート番号, 音量の段 0〜21」が続く）
ENG_CMD_X:
        CP 83H
        JR NZ,ENG_CMD_3
        CALL ENG_NS         ; $83：PCM1 を鳴らし始める
        PUSH AF
        LD A,C
        LD (ENG_PCMVOL),A
        POP AF
        PUSH HL
        CALL ENG_PCMON
        POP HL
        JP ENG_CMD
ENG_CMD_3:
        CP 84H
        JR NZ,ENG_CMD_5
        CALL ENG_PCMSTOP    ; $84：PCM1 を止める（HL は保つ）
        JP ENG_CMD
ENG_CMD_5:
        CP 85H
        JR NZ,ENG_CMD_6
        XOR A               ; $85：PCM2 の1つ目の声を鳴らし始める
ENG_CMD_P2L:
        LD (ENG_P2L),A
        CALL ENG_NS
        PUSH AF
        LD A,C
        LD (ENG_PCM2VOL),A
        POP AF
        PUSH HL
        CALL ENG_PCM2ON
        POP HL
        JP ENG_CMD
ENG_CMD_6:
        CP 86H
        JR NZ,ENG_CMD_4
        XOR A               ; $86：PCM2 の1つ目の声を止める（HL は保つ）
        CALL ENG_P2STOPL
        JP ENG_CMD
ENG_CMD_4:
        CP 96H              ; $96：PCM2 の2つ目の声を鳴らし始める
        JR NZ,ENG_CMD_4A
        LD A,1
        JR ENG_CMD_P2L
ENG_CMD_4A:
        CP 97H              ; $97：PCM2 の2つ目の声を止める
        JR NZ,ENG_CMD_4B
        LD A,1
        CALL ENG_P2STOPL
        JP ENG_CMD
; HL の「ノート番号, 音量の段」を読む：A = ノート番号、C = 段（フェードアウトで下げる分を足す。22 以上なら鳴らさない。HL を進める。B を壊す）
ENG_NS:
        LD B,(HL)
        INC HL
        LD A,(ENG_PFADE)
        ADD A,(HL)
        LD C,A
        INC HL
        LD A,B
        RET
ENG_CMD_4B:
        CP 87H
        JR Z,ENG_CMD_LOOP
        CP 89H
        JR Z,ENG_CMD_BANK
        DEC HL              ; $88（と、使わない命令）：曲の終わり。ここで止まって待つ
        LD (ENG_PTR),HL
        CALL ENG_WINBACK
        LD A,1
        LD (ENG_END),A
        XOR A
        LD (ENG_STATE),A
        CALL ENG_PCMSTOPALL
        LD A,1
        LD (ENG_EVENT),A
        RET
ENG_CMD_BANK:
        LD HL,0             ; $89：次のバンクの先頭へ
        LD A,(ENG_BANK)
        INC A
        JR ENG_CMD_B
ENG_CMD_LOOP:
        LD HL,(ENG_LOOPT)   ; $87：ループで戻る位置へ。今の位置の時刻も戻す
        LD (ENG_TICKS),HL
        LD A,(ENG_LOOPT+2)
        LD (ENG_TICKS+2),A
        LD HL,(ENG_HDR+24)
        LD A,(ENG_HDR+26)
        CALL ENG_POS
ENG_CMD_B:
        LD (ENG_BANK),A
        LD BC,IO_BANK
        OUT (C),A
        JP ENG_CMD

; 特別なレジスタの印の表（ENG_RFLAG）を作る：$08（キーオン）＝1、$19（AMD・PMD）＝2、$60〜$7F（TL）＝3、$20〜$27（ALG）＝4、ほかは 0
ENG_INITFLAG:
        LD HL,ENG_RFLAG
        LD B,0
ENG_INITFLAG_1:
        LD (HL),0
        INC L
        DJNZ ENG_INITFLAG_1
        LD L,08H
        LD (HL),1
        LD L,19H
        LD (HL),2
        LD L,60H
        LD B,20H
ENG_INITFLAG_2:
        LD (HL),3
        INC L
        DJNZ ENG_INITFLAG_2
        LD L,20H
        LD B,8
ENG_INITFLAG_3:
        LD (HL),4
        INC L
        DJNZ ENG_INITFLAG_3
        RET

; バンク A の窓の中と、メインRAM の間で写す（HL から DE へ BC バイト。窓は ENG_WIN に戻す。A を壊す）
; ENG_XCOPY_1 は前と同じバンクで続ける
ENG_XCOPY:
        LD (ENG_XBANK),A
ENG_XCOPY_1:
        PUSH BC
        LD A,(ENG_XBANK)
        LD BC,IO_BANK
        OUT (C),A
        POP BC
        LDIR
        PUSH BC
        LD A,(ENG_WIN)
        LD BC,IO_BANK
        OUT (C),A
        POP BC
        RET


; 曲データの中の位置 A:HL を、バンク A と窓の中の番地 HL に分ける
ENG_POS:
        ADD A,A
        BIT 7,H
        RET Z
        RES 7,H
        INC A
        RET

; ---- 音源に書く ----
; 入力: D = レジスタ、E = 値（A, BC, HL, E を壊す。D は保つ）
; 影に書き、ミュート中の ch なら音量を消して書く
ENG_W1:
        LD H,SH_OPM1/256
        LD BC,IO_OPM1
        LD A,(ENG_MUTEFM)
        JR ENG_WOPM
ENG_W2:
        LD H,SH_OPM2/256
        LD BC,IO_OPM2
        LD A,(ENG_MUTEFM+1)
ENG_WOPM:
        LD L,D
        PUSH AF
        LD A,D
        CP 08H              ; キーオン／オフは ch ごとに控える（画面の表示用）
        JR NZ,ENG_WOPM_0
        LD A,E
        AND 07H
        BIT 0,H             ; OPM#2 の影（SH_OPM2）なら 8 から
        JR Z,ENG_WOPM_K
        ADD A,8
ENG_WOPM_K:
        PUSH HL
        LD HL,ENG_KON
        ADD A,L
        LD L,A
        JR NC,ENG_WOPM_K2
        INC H
ENG_WOPM_K2:
        LD A,E
        AND 78H
        LD (HL),A
        POP HL
        LD A,D
ENG_WOPM_0:
        CP 19H
        JR NZ,ENG_WOPM_1
        BIT 7,E
        JR NZ,ENG_WOPM_1
        LD L,02H            ; AMD は $02 の場所に控える（$02 は YM2151 にないレジスタで、曲データにも出てこない）
ENG_WOPM_1:
        LD (HL),E
        POP HL              ; H = ミュートの bit（ch0〜7）
        LD A,D
        SUB 60H             ; TL（$60〜$7F）か
        CP 20H
        JR NC,ENG_OPMOUT
        AND 07H
        INC A
        LD L,A
        LD A,H
ENG_WOPM_2:
        RRCA
        DEC L
        JR NZ,ENG_WOPM_2
        JP NC,FD_TL
        LD E,7FH            ; ミュート中は TL を 127 で書く
; OPM に書く（D = レジスタ、E = 値、BC = データのポート。BC, DE は保つ）
ENG_OPMOUT:
        DEC C
        OUT (C),D
        INC C
ENG_OPMOUT_1:
        DB 0EDH,70H         ; IN F,(C)：bit7 がビジー
        JP M,ENG_OPMOUT_1
        OUT (C),E
        RET

ENG_WP:
        LD A,D
        AND 0FH
        LD D,A
        LD H,SH_PSG/256
        LD L,A
        LD (HL),E
        LD A,D
        SUB 8               ; 音量（8〜10）か
        CP 3
        JR NC,ENG_PSGOUT
        INC A
        LD L,A
        LD A,(ENG_MUTESSG)
ENG_WP_1:
        RRCA
        DEC L
        JR NZ,ENG_WP_1
        JP NC,FD_PSG
        LD E,0              ; ミュート中は音量 0 で書く
; PSG に書く（D = レジスタ、E = 値。DE は保つ）
ENG_PSGOUT:
        LD BC,IO_PSGR
        OUT (C),D
        LD B,IO_PSGD/256
        OUT (C),E
        RET

; PCM を鳴らし始める（A = ノート番号）。今の PCM1 からそのノート番号のスロットを探して鳴らす。なければ、鳴っている音を
; 止めて無音にする（前は曲データにスロット番号が入っていた）。ミュート中は何もしない
ENG_PCMON:
        LD E,A
        LD A,(ENG_MUTEPCM)
        OR A
        RET NZ
        LD A,(ENG_PCMVOL)   ; フェードアウトで表の外まで下がった：無音
        CP 22
        JP NC,ENG_PCMSTOP
        LD A,(ENG_PCMRATE)  ; 周波数は今の PCM のもの
        LD (ENG_P1R),A
        LD A,E
        AND 7FH
        LD HL,X_N2S1
        ADD A,L
        LD L,A
        JR NC,ENG_PCMON_0
        INC H
ENG_PCMON_0:
        LD A,(HL)
        CP 0FFH
        JP Z,ENG_PCMSTOP
        LD E,A
        LD HL,ENG_PCMMAX
        CP (HL)
        RET NC
        LD H,PCM_VALID/256
        LD L,E
        LD A,(HL)
        OR A
        RET Z
        LD A,0FFH           ; 試聴中なら、曲の PCM に替わる
        LD (ENG_TSLOT),A
        PUSH DE             ; 波形の長さの分だけ鳴らしたら止める（ノートがスロットより長くても、次のスロットを
        LD A,(ENG_P1R)      ; 鳴らさない）
        LD C,A
        LD A,E
        CALL ENG_P1TICKS
        LD (ENG_TLEFT),HL
        LD HL,ENG_SKNEW     ; このティックで鳴らし始めた（ENG_SKIP で進めない）
        SET 0,(HL)
        POP DE
        LD H,PCM_VALID/256
        LD A,E
        LD (ENG_PCMNOW),A
        ADD A,A
        ADD A,40H           ; PCM_ADRT の下位
        LD L,A
        LD A,(HL)
        INC L
        LD E,(HL)
        LD H,A
        LD L,0
        LD A,(ENG_PCMVOL)
        LD C,A
        LD A,(ENG_P1R)
        JP PX_START1

; PCM1 のスロット A を周波数の番号 C で鳴らすティック数 → HL（PCM_TICKS）。
; 波形の終わりより先は読まない。曲の発音と試聴で使う。AF, BC, DE を壊す
ENG_P1TICKS:
        LD L,A              ; 長さ：PCM_LEN + スロット × 3
        LD H,0
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,PCM_LEN
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD A,(HL)
        EX DE,HL
        LD E,A              ; E:H:L = 長さ
        LD A,C
        JP PCM_TICKS

; 2ch目の PCM を鳴らし始める（A = ノート番号。PCM1 と同じく、なければ鳴っている音を止めて無音にする）。
; ミュート中は何もしない。PX2_TBL：スロットごとに GRAM の番地（2）、バンク（1）、鳴らすティック数（2）、受け取り済み（1）
; 2ch目は2つの声まで鳴らす。声（ENG_P2L。0＝1つ目、1＝2つ目）ごとに鳴らす。その声で鳴っている音は止めてから。
; 2ch目の A が空いていれば A で、A が鳴っていれば B で鳴らす（B は A と同じバンクのスロットだけ。違えば鳴らさない）
ENG_PCM2ON:
        LD E,A
        LD A,(ENG_MUTEPCM2)
        OR A
        RET NZ
        PUSH DE
        LD A,(ENG_P2L)
        CALL ENG_P2STOPL
        POP DE
        LD A,(ENG_PCM2VOL)  ; フェードアウトで表の外まで下がった：無音
        CP 22
        RET NC
        LD A,E
        AND 7FH
        LD HL,X_N2S2
        ADD A,L
        LD L,A
        JR NC,ENG_PCM2ON_0
        INC H
ENG_PCM2ON_0:
        LD A,(HL)
        CP 0FFH
        RET Z               ; PCM にないノート（その声の音は上で止めた）
        LD E,A
        LD A,(ENG_P2LA)
        INC A
        JP NZ,ENG_P2ONB
        LD A,E
        CALL PX2_ENT
        PUSH HL
        LD BC,5
        ADD HL,BC
        LD A,(HL)
        POP HL
        OR A
        RET Z
        LD A,E              ; 試聴中なら、曲の PCM に替わる
        LD (ENG_PCM2NOW),A
        LD A,0FFH
        LD (ENG_TSLOT2),A
        LD E,(HL)           ; GRAM の番地
        INC HL
        LD D,(HL)
        INC HL
        LD B,(HL)           ; バンク
        INC HL
        LD A,(HL)           ; ティック数
        INC HL
        LD H,(HL)
        LD L,A
        PUSH HL
        EX DE,HL
        LD A,(ENG_PCM2VOL)  ; 音量の段
        LD C,A
        LD A,B
        LD (ENG_P2BANK),A   ; A のバンク（B は同じバンクのスロットだけ）
        LD A,(PX2_RATE)     ; 周波数は今の PCM のもの
        CALL PX_START2
        POP HL
        LD (ENG_TLEFT2),HL
        LD HL,ENG_SKNEW
        SET 1,(HL)
        LD A,(ENG_P2L)
        LD (ENG_P2LA),A
        RET

; B で鳴らす（E = スロット）。A と違うバンクのスロットなら鳴らさない
ENG_P2ONB:
        LD A,E
        CALL PX2_ENT
        PUSH HL
        LD BC,5
        ADD HL,BC
        LD A,(HL)
        POP HL
        OR A
        RET Z               ; 受け取っていない
        LD A,E
        LD (ENG_PCM2NOWB),A
        LD E,(HL)           ; GRAM の番地
        INC HL
        LD D,(HL)
        INC HL
        LD A,(ENG_P2BANK)   ; バンクが A と違えば鳴らさない
        CP (HL)
        RET NZ
        INC HL
        LD A,(HL)           ; ティック数
        INC HL
        LD H,(HL)
        LD L,A
        PUSH HL
        EX DE,HL
        LD A,(ENG_PCM2VOL)
        LD C,A
        LD A,(PX2_RATE)
        CALL PX_START2B
        POP HL
        LD (ENG_TLEFT2B),HL
        LD HL,ENG_SKNEW
        SET 2,(HL)
        LD A,(ENG_P2L)
        LD (ENG_P2LB),A
        RET

; 声 A（0／1）で鳴っている音を止める（鳴っていなければ何もしない。レジスタは保つ）
ENG_P2STOPL:
        PUSH AF
        PUSH HL
        LD HL,ENG_P2LA
        CP (HL)
        JR NZ,ENG_P2STOPL_1
        CALL ENG_P2STOPA
        JR ENG_P2STOPL_9
ENG_P2STOPL_1:
        LD HL,ENG_P2LB
        CP (HL)
        CALL Z,ENG_P2STOPB
ENG_P2STOPL_9:
        POP HL
        POP AF
        RET

; 2ch目の A を止める。B が鳴っていれば、B を A に移す（レジスタは保つ）
ENG_P2STOPA:
        PUSH AF
        LD A,(ENG_P2LB)
        INC A
        JR Z,ENG_P2STOPA_1
        CALL PX_MOVEB
        PUSH HL
        LD HL,(ENG_TLEFT2B)
        LD (ENG_TLEFT2),HL
        LD HL,0
        LD (ENG_TLEFT2B),HL
        POP HL
        LD A,(ENG_P2LB)
        LD (ENG_P2LA),A
        LD A,(ENG_PCM2NOWB)
        LD (ENG_PCM2NOW),A
        LD A,0FFH
        LD (ENG_P2LB),A
        LD (ENG_PCM2NOWB),A
        POP AF
        RET
ENG_P2STOPA_1:
        POP AF
        JP ENG_PCM2STOP

; 2ch目の B を止める（レジスタは保つ）
ENG_P2STOPB:
        PUSH AF
        LD A,0FFH
        LD (ENG_P2LB),A
        LD (ENG_PCM2NOWB),A
        XOR A
        LD (ENG_TLEFT2B),A
        LD (ENG_TLEFT2B+1),A
        POP AF
        JP PX_STOP2B

; 2ch目の PCM の表の、スロット A の場所 → HL（PX2_TBL + スロット × 6。BC, DE は保つ）
PX2_ENT:
        PUSH DE
        LD L,A
        LD H,0
        ADD HL,HL
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,PX2_TBL
        ADD HL,DE
        POP DE
        RET

; 2ch目の PCM を止める（A も B も。画面の「発音中」と試聴も消す。レジスタは保つ）
ENG_PCM2STOP:
        PUSH AF
        LD A,0FFH
        LD (ENG_PCM2NOW),A
        LD (ENG_TSLOT2),A
        LD (ENG_P2LA),A
        LD (ENG_P2LB),A
        LD (ENG_PCM2NOWB),A
        XOR A
        LD (ENG_TLEFT2),A
        LD (ENG_TLEFT2+1),A
        LD (ENG_TLEFT2B),A
        LD (ENG_TLEFT2B+1),A
        POP AF
        JP PX_STOP2

; ENG_PCMMAX（8/16/32/64）から、スロットごとの EMM のアドレスの表を作る
ENG_PCMTBL:
        LD A,(ENG_PCMMAX)
        LD B,A
        LD HL,1000H         ; 1MB を上位・中位で表したもの
ENG_PCMTBL_1:
        SRL B
        JR Z,ENG_PCMTBL_2
        SRL H
        RR L
        JR ENG_PCMTBL_1
ENG_PCMTBL_2:
        EX DE,HL            ; DE = 1スロットの大きさ
        LD HL,0
        LD BC,PCM_ADRT
        LD A,64
ENG_PCMTBL_3:
        PUSH AF
        LD A,L
        LD (BC),A
        INC BC
        LD A,H
        LD (BC),A
        INC BC
        ADD HL,DE
        POP AF
        DEC A
        JR NZ,ENG_PCMTBL_3
        RET

; ---- 位置 ----
; 曲の先頭に戻す（影もすべて 0 に）
ENG_RESET:
        XOR A
        LD (ENG_BANK),A
        LD (ENG_WAIT),A
        LD (ENG_END),A
        LD H,A
        LD L,A
        LD (ENG_PTR),HL
        LD (ENG_TICKS),HL
        LD (ENG_TICKS+2),A
        LD HL,SH_OPM1
        LD DE,SH_OPM1+1
        LD (HL),A
        LD BC,512-1
        LDIR
        LD HL,SH_PSG
        LD DE,SH_PSG+1
        LD (HL),A
        LD BC,16-1
        LDIR
        RET

; 音源には書かず影だけを書きながら、ENG_TARGET のティックまで進める（曲の終わりに着いたらそこまで）
; 演奏を止めてから呼ぶ。ループする曲では、戻った後の時刻で ENG_TARGET に着けばよい。
; 巻き戻しは先頭から読み直すので、ENG_STEP を使わずに、窓を曲データのバンクにしたまま速く読む。PCM の命令は飛ばす
ENG_SEEK:
        LD A,(ENG_BANK)
        LD BC,IO_BANK
        OUT (C),A
        LD HL,(ENG_PTR)
ENG_SEEK_1:
        LD A,(ENG_END)
        OR A
        JP NZ,ENG_SEEK_9
        LD A,(ENG_TICKS)    ; 2048 ティックごとに印を残す
        OR A
        JR NZ,ENG_SEEK_1B
        LD A,(ENG_TICKS+1)
        AND 7
        JR NZ,ENG_SEEK_1B
        PUSH HL
        LD (ENG_PTR),HL     ; 読んでいる位置は HL にあるので、写す前に書いておく
        CALL ENG_CPSAVE
        LD A,(ENG_BANK)
        LD BC,IO_BANK
        OUT (C),A
        POP HL
ENG_SEEK_1B:
        PUSH HL
        LD HL,(ENG_TICKS)
        LD DE,(ENG_TARGET)
        OR A
        SBC HL,DE
        JR NZ,ENG_SEEK_2
        LD A,(ENG_TICKS+2)
        LD HL,ENG_TARGET+2
        CP (HL)
        JR NZ,ENG_SEEK_2
        POP HL
        JP ENG_SEEK_9
ENG_SEEK_2:
        LD A,(ENG_WAIT)
        OR A
        JR Z,ENG_SEEK_6
        ; 待ちの途中：目的の位置まで待ちより遠ければまとめて進め、近ければ1ティックだけ進める。
        ; まとめて進めるのは、次の印の位置（2048 ティックごと）まで
        LD C,A
        LD A,(ENG_TICKS+1)
        AND 7
        LD H,A
        LD A,(ENG_TICKS)
        LD L,A
        EX DE,HL
        LD HL,0800H
        OR A
        SBC HL,DE           ; 次の印までのティック数（1〜2048）
        LD A,H
        OR A
        JR NZ,ENG_SEEK_3
        LD A,L
        CP C
        JR NC,ENG_SEEK_3
        LD C,A              ; 待ちより近い
ENG_SEEK_3:
        LD HL,(ENG_TARGET)
        LD DE,(ENG_TICKS)
        OR A
        SBC HL,DE
        LD A,(ENG_TICKS+2)
        LD E,A
        LD A,(ENG_TARGET+2)
        SBC A,E
        JR NZ,ENG_SEEK_4    ; 65536 ティック以上先（か、ループで戻った後に着く位置）
        LD A,H
        OR A
        JR NZ,ENG_SEEK_4
        LD A,C
        CP L
        JR C,ENG_SEEK_4
        LD C,1              ; 目的の位置が待ちの中：1ティックだけ
ENG_SEEK_4:
        LD A,(ENG_WAIT)     ; 待ちを C だけ減らし、時刻を C だけ進める
        SUB C
ENG_SEEK_5:
        LD (ENG_WAIT),A
        LD HL,(ENG_TICKS)
        LD B,0
        ADD HL,BC
        LD (ENG_TICKS),HL
        JR NC,ENG_SEEK_6B
        LD HL,ENG_TICKS+2
        INC (HL)
ENG_SEEK_6B:
        POP HL
        JP ENG_SEEK_1
ENG_SEEK_6:
        POP HL
; 1ティック分の命令を読む
ENG_SEEK_7:
        LD A,(HL)
        INC HL
        CP 80H
        JR NC,ENG_SEEK_C
        LD (ENG_WAIT),A     ; 待ち：このティックはここまで
        LD DE,ENG_TICKS
        LD A,(DE)
        INC A
        LD (DE),A
        JP NZ,ENG_SEEK_1
        INC DE
        LD A,(DE)
        INC A
        LD (DE),A
        JP NZ,ENG_SEEK_1
        INC DE
        LD A,(DE)
        INC A
        LD (DE),A
        JP ENG_SEEK_1
ENG_SEEK_C:
        CP 83H
        JR NC,ENG_SEEK_C2
        LD C,(HL)           ; $80〜$82：影に書くだけ
        INC HL
        LD E,(HL)
        INC HL
        CP 81H
        JR Z,ENG_SEEK_O2
        JR NC,ENG_SEEK_P
        LD B,SH_OPM1/256
ENG_SEEK_O:
        LD A,C
        CP 19H
        JR NZ,ENG_SEEK_O1
        BIT 7,E
        JR NZ,ENG_SEEK_O1
        LD C,02H            ; AMD は $02 の場所
ENG_SEEK_O1:
        LD A,E
        LD (BC),A
        JR ENG_SEEK_7
ENG_SEEK_O2:
        LD B,SH_OPM2/256
        JR ENG_SEEK_O
ENG_SEEK_P:
        LD A,C
        AND 0FH
        LD C,A
        LD B,SH_PSG/256
        LD A,E
        LD (BC),A
        JR ENG_SEEK_7
ENG_SEEK_C2:
        JR Z,ENG_SEEK_C3    ; $83・$85・$96（ノート番号と段が続く）：PCM は鳴らさない
        CP 85H
        JR Z,ENG_SEEK_C3
        CP 96H
        JR NZ,ENG_SEEK_C4
ENG_SEEK_C3:
        INC HL
        INC HL
        JR ENG_SEEK_7
ENG_SEEK_C4:
        CP 84H              ; $84・$86・$97：PCM を止める（何もしない）
        JR Z,ENG_SEEK_7
        CP 86H
        JR Z,ENG_SEEK_7
        CP 97H
        JR Z,ENG_SEEK_7
        CP 87H
        JR Z,ENG_SEEK_LOOP
        CP 89H
        JR Z,ENG_SEEK_BANK
        DEC HL              ; $88：曲の終わり
        LD A,1
        LD (ENG_END),A
        XOR A
        LD (ENG_STATE),A
        JR ENG_SEEK_9
ENG_SEEK_BANK:
        LD HL,0
        LD A,(ENG_BANK)
        INC A
        JR ENG_SEEK_B1
ENG_SEEK_LOOP:
        LD HL,(ENG_LOOPT)
        LD (ENG_TICKS),HL
        LD A,(ENG_LOOPT+2)
        LD (ENG_TICKS+2),A
        LD HL,(ENG_HDR+24)
        LD A,(ENG_HDR+26)
        CALL ENG_POS
ENG_SEEK_B1:
        LD (ENG_BANK),A
        LD BC,IO_BANK
        OUT (C),A
        JP ENG_SEEK_7
ENG_SEEK_9:
        LD (ENG_PTR),HL
        JP ENG_WINBACK

; ENG_TARGET の位置へ移す（影だけ。演奏を止めてから呼ぶ）
; 目的の位置より前で一番近い印から読み進める。今の位置のほうが近ければ今の位置から、印がなければ先頭から
ENG_GOTO:
        LD A,(ENG_TARGET+2) ; 印の番号 = 目的の時刻 ÷ 2048（255 まで）
        CP 8
        LD A,0FFH
        JR NC,ENG_GOTO_1
        LD A,(ENG_TARGET+2)
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,A
        LD B,A
        LD A,(ENG_TARGET+1)
        RRCA
        RRCA
        RRCA
        AND 1FH
        OR B
ENG_GOTO_1:
        LD L,A
        LD H,CP_VALID/256
ENG_GOTO_2:
        LD A,(HL)
        OR A
        JR NZ,ENG_GOTO_3
        LD A,L
        OR A
        JR Z,ENG_GOTO_N
        DEC L
        JR ENG_GOTO_2
ENG_GOTO_N:
        LD L,0FFH           ; 印がない（ENG_CPT は 0）
        XOR A
        LD (ENG_CPT+1),A
        LD (ENG_CPT+2),A
        JR ENG_GOTO_4
ENG_GOTO_3:
        LD A,L              ; 印の時刻 = 番号 × 2048
        ADD A,A
        ADD A,A
        ADD A,A
        LD (ENG_CPT+1),A
        LD A,L
        RRCA
        RRCA
        RRCA
        RRCA
        RRCA
        AND 07H
        LD (ENG_CPT+2),A
ENG_GOTO_4:
        XOR A
        LD (ENG_CPT),A
        LD A,L
        LD (ENG_CPI),A
        ; 今の位置が「印 ≦ 今 ≦ 目的」なら、今の位置から読み進める
        LD A,(ENG_END)
        OR A
        JR NZ,ENG_GOTO_5
        LD DE,ENG_TARGET
        LD HL,ENG_TICKS
        CALL ENG_CMP24
        JR C,ENG_GOTO_5
        LD DE,ENG_TICKS
        LD HL,ENG_CPT
        CALL ENG_CMP24
        JP NC,ENG_SEEK
ENG_GOTO_5:
        LD A,(ENG_CPI)
        INC A
        JR NZ,ENG_GOTO_6
        CALL ENG_RESET
        JP ENG_SEEK
ENG_GOTO_6:
        DEC A               ; 印の影と位置を戻す
        CALL ENG_CPADR
        LD DE,SH_OPM1
        LD BC,512
        CALL ENG_XCOPY
        LD DE,SH_PSG
        LD BC,16
        CALL ENG_XCOPY_1
        LD DE,ENG_BANK
        LD BC,7
        CALL ENG_XCOPY_1
        XOR A
        LD (ENG_END),A
        JP ENG_SEEK

; (DE) と (HL) の3バイトの数を比べる。CY = 1 なら (DE) < (HL)（A, DE, HL を壊す）
ENG_CMP24:
        LD A,(DE)
        SUB (HL)
        INC DE
        INC HL
        LD A,(DE)
        SBC A,(HL)
        INC DE
        INC HL
        LD A,(DE)
        SBC A,(HL)
        RET

; 印を残す（ENG_TICKS が 2048 の倍数のときに呼ぶ）。影と位置を、バンクRAM の空きの 1KB に写す
; 窓を切り替える間は割込みを止める（A, BC, DE, HL を壊す）
ENG_CPSAVE:
        LD A,(ENG_TICKS+2)
        CP 8
        RET NC
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,A
        LD B,A
        LD A,(ENG_TICKS+1)
        RRCA
        RRCA
        RRCA
        AND 1FH
        OR B                ; A = 印の番号
        LD HL,ENG_CPMAX
        CP (HL)
        RET NC
        LD L,A
        LD H,CP_VALID/256
        LD C,(HL)
        INC C
        DEC C
        RET NZ              ; もう残してある
        LD (HL),1
        LD C,A
        LD A,C
        CALL ENG_CPADR
        EX DE,HL
        LD HL,SH_OPM1
        LD BC,512
        CALL ENG_XCOPY
        LD HL,SH_PSG
        LD BC,16
        CALL ENG_XCOPY_1
        LD HL,ENG_BANK      ; ENG_BANK, ENG_PTR, ENG_WAIT, ENG_TICKS（続けて置いてある7バイト）
        LD BC,7
        JP ENG_XCOPY_1

; 印の番号 A の置き場所 → A = バンク、HL = 窓の中の番地（BC を壊す）
ENG_CPADR:
        LD C,A
        LD B,0
        LD HL,(ENG_CPBASE)
        ADD HL,BC           ; HL = 1KB 単位の位置
        LD A,L
        AND 1FH
        ADD A,A
        ADD A,A
        LD B,A
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD A,H
        LD H,B
        LD L,0
        RET

; 曲データを受け取ったときに、印を消して置き場所を決める
; 入力: A:HL = 空きの始まり（曲データの中の位置）、C:DE = 空きの終わり
ENG_CPINIT:
        PUSH AF
        PUSH HL
        LD HL,CP_VALID
        LD B,0
ENG_CPINIT_1:
        LD (HL),0
        INC L
        DJNZ ENG_CPINIT_1
        POP HL
        POP AF
        ; 始まり：1KB 単位に切り上げ（(A:HL + $3FF) ÷ $400）
        PUSH DE
        LD DE,03FFH
        ADD HL,DE
        ADC A,0
        POP DE
        LD L,H
        LD H,A
        SRL H
        RR L
        SRL H
        RR L
        LD (ENG_CPBASE),HL
        ; 終わり：1KB 単位に切り捨て（C:DE ÷ $400）
        LD E,D
        LD D,C
        SRL D
        RR E
        SRL D
        RR E
        EX DE,HL            ; HL = 終わり、DE = 始まり
        OR A
        SBC HL,DE
        JR NC,ENG_CPINIT_2
        LD HL,0
ENG_CPINIT_2:
        LD A,H              ; 255 個まで
        OR A
        LD A,L
        JR Z,ENG_CPINIT_3
        LD A,0FFH
ENG_CPINIT_3:
        LD (ENG_CPMAX),A
        RET

; 影を音源にまとめて書き、全chをキーオフし、PCM を止める（位置を変えた後、演奏を始める前）
ENG_FLUSH:
        CALL ENG_PCMSTOPALL
        LD D,0FH
        CALL ENG_FL2
        LD D,18H
        CALL ENG_FL2
        LD D,1BH
        CALL ENG_FL2
        ; $19：PMD（影の bit7 が立っていれば）と AMD（$02 の場所の影）
        LD A,(SH_OPM1+19H)
        LD E,A
        LD D,19H
        BIT 7,E
        CALL NZ,ENG_W1
        LD A,(SH_OPM1+02H)
        LD E,A
        LD D,19H
        CALL ENG_W1
        LD A,(SH_OPM2+19H)
        LD E,A
        LD D,19H
        BIT 7,E
        CALL NZ,ENG_W2
        LD A,(SH_OPM2+02H)
        LD E,A
        LD D,19H
        CALL ENG_W2
        LD D,20H
ENG_FLUSH_1:
        CALL ENG_FL2
        INC D
        JR NZ,ENG_FLUSH_1
        LD D,0
ENG_FLUSH_2:
        CALL ENG_FLP
        INC D
        LD A,D
        CP 13
        JR NZ,ENG_FLUSH_2
        JR ENG_KEYOFF

; レジスタ D の影を、2つの OPM に書き直す（D は保つ）
ENG_FL2:
        PUSH DE
        LD H,SH_OPM1/256
        LD L,D
        LD E,(HL)
        CALL ENG_W1
        POP DE
        PUSH DE
        LD H,SH_OPM2/256
        LD L,D
        LD E,(HL)
        CALL ENG_W2
        POP DE
        RET

; PSG のレジスタ D の影を書き直す（D は保つ）
ENG_FLP:
        PUSH DE
        LD H,SH_PSG/256
        LD L,D
        LD E,(HL)
        CALL ENG_WP
        POP DE
        RET

; PCM を止める（画面の「発音中」と試聴も消す。レジスタは保つ）
ENG_PCMSTOP:
        PUSH AF
        LD A,0FFH
        LD (ENG_PCMNOW),A
        LD (ENG_TSLOT),A
        XOR A
        LD (ENG_TLEFT),A
        LD (ENG_TLEFT+1),A
        POP AF
        JP PX_STOP1

; 2ch とも止める（レジスタは保つ）
ENG_PCMSTOPALL:
        CALL ENG_PCMSTOP
        JP ENG_PCM2STOP

; 全chをキーオフする（影は変えない）
ENG_KEYOFF:
        PUSH HL
        LD HL,ENG_KON
        LD B,16
ENG_KEYOFF_0:
        LD (HL),0
        INC HL
        DJNZ ENG_KEYOFF_0
        POP HL
        LD BC,IO_OPM1
        CALL ENG_KO8
        LD BC,IO_OPM2
ENG_KO8:
        LD DE,0800H         ; D = $08、E = ch
ENG_KO8_1:
        CALL ENG_OPMOUT
        INC E
        LD A,E
        CP 8
        JR NZ,ENG_KO8_1
        RET

; 音を止める：PCM を止め、全chをキーオフし、SSG の音量を 0 にする（影は変えない。停止と一時停止）
ENG_SILENCE:
        CALL ENG_PCMSTOPALL
        CALL ENG_KEYOFF
        LD DE,0800H
ENG_SILENCE_1:
        CALL ENG_PSGOUT
        INC D
        LD A,D
        CP 11
        JR NZ,ENG_SILENCE_1
        RET

; ミュートを変えたあとに呼ぶ。演奏中なら FM の TL と SSG の音量を書き直す
ENG_MUTEAPPLY:
        LD A,(ENG_MUTEPCM)
        OR A
        CALL NZ,ENG_PCMSTOP
        LD A,(ENG_MUTEPCM2)
        OR A
        CALL NZ,ENG_PCM2STOP
        LD A,(ENG_STATE)
        OR A
        RET Z
        LD D,60H
ENG_MUTEAPPLY_1:
        DI                  ; ティック割込みの書き込みと混ざらないように
        CALL ENG_FL2
        EI
        INC D
        LD A,D
        CP 80H
        JR NZ,ENG_MUTEAPPLY_1
        LD D,8
ENG_MUTEAPPLY_2:
        DI
        CALL ENG_FLP
        EI
        INC D
        LD A,D
        CP 11
        JR NZ,ENG_MUTEAPPLY_2
        RET

; ---- 曲データを受け取ったとき ----
; 書き込み列を最後まで読み、総再生時間（ENG_TOTAL）とループの戻り先の時刻（ENG_LOOPT）を求める
; ループの戻り先は、待ちの命令の直後（か先頭）にあるので、そこでだけ比べる
ENG_MEASURE:
        LD A,0FFH
        LD (ENG_LB),A
        LD A,(ENG_HDR+5)
        AND 2
        JR Z,ENG_MEASURE_0
        LD HL,(ENG_HDR+24)
        LD A,(ENG_HDR+26)
        CALL ENG_POS
        LD (ENG_LB),A
        LD (ENG_LP),HL
ENG_MEASURE_0:
        XOR A
        LD H,A
        LD L,A
        LD (ENG_TOTAL),HL
        LD (ENG_TOTAL+2),A
        LD (ENG_LOOPT),HL
        LD (ENG_LOOPT+2),A
        LD (ENG_MB),A
        CALL ENG_WINSET
        LD HL,0
ENG_MEASURE_1:
        LD A,(HL)
        INC HL
        CP 80H
        JR NC,ENG_MEASURE_3
        INC A               ; 待ち：A+1 ティック
        PUSH HL
        LD E,A
        LD D,0
        LD HL,(ENG_TOTAL)
        ADD HL,DE
        LD (ENG_TOTAL),HL
        JR NC,ENG_MEASURE_2
        LD HL,ENG_TOTAL+2
        INC (HL)
ENG_MEASURE_2:
        POP HL
        LD A,(ENG_LB)       ; ループの戻り先か
        LD B,A
        LD A,(ENG_MB)
        CP B
        JR NZ,ENG_MEASURE_1
        LD DE,(ENG_LP)
        PUSH HL
        OR A
        SBC HL,DE
        POP HL
        JR NZ,ENG_MEASURE_1
        LD DE,(ENG_TOTAL)
        LD (ENG_LOOPT),DE
        LD A,(ENG_TOTAL+2)
        LD (ENG_LOOPT+2),A
        JR ENG_MEASURE_1
ENG_MEASURE_3:
        CP 83H
        JR C,ENG_MEASURE_S2
        JR Z,ENG_MEASURE_S2 ; $83・$85・$96：ノート番号と段が続く
        CP 85H
        JR Z,ENG_MEASURE_S2
        CP 96H
        JR Z,ENG_MEASURE_S2
ENG_MEASURE_4:
        CP 87H
        JR Z,ENG_MEASURE_9
        CP 88H
        JR Z,ENG_MEASURE_9
        CP 89H
        JR NZ,ENG_MEASURE_1
        LD A,(ENG_MB)
        INC A
        LD (ENG_MB),A
        CALL ENG_WINSET
        LD HL,0
        JR ENG_MEASURE_1
ENG_MEASURE_S2:
        INC HL
ENG_MEASURE_S1:
        INC HL
        JR ENG_MEASURE_1
ENG_MEASURE_9:
        JR ENG_WINMAIN

; ---- 窓 ----
; 窓をバンク A にする（A = $10 でメインRAM。BC は保つ）
ENG_WINSET:
        LD (ENG_WIN),A
        PUSH BC
        LD BC,IO_BANK
        OUT (C),A
        POP BC
        RET
ENG_WINMAIN:
        LD A,10H
        JR ENG_WINSET
; ENG_WIN の窓に戻す（ティックの処理の終わり）
ENG_WINBACK:
        LD A,(ENG_WIN)
        LD BC,IO_BANK
        OUT (C),A
        RET

; ---- 作業領域 ----
ENG_WIN:     DB 10H         ; 今の窓（ティック割込みが戻す先）
ENG_STATE:   DB 0           ; 1：演奏中（ティック割込みが進める）、2：曲を始めるところ（ティックを数えるだけ。X_PLAY）
ENG_BANK:    DB 0           ; 今の位置（バンク、窓の中の番地、残りの待ち、時刻）
ENG_PTR:     DW 0
ENG_WAIT:    DB 0
ENG_TICKS:   DS 3
ENG_END:     DB 0           ; 1：曲の終わりに着いた
ENG_PEND:    DB 0
ENG_EVENT:   DB 0           ; 1：演奏中に曲の終わりに着いた（メインの処理が見て 0 に戻す）
ENG_CLOCK:   DW 0           ; 200Hz で1ずつ増える
ENG_TARGET:  DS 3
ENG_HDR:     DS 64          ; 曲データの先頭部分（.X21）
ENG_TOTAL:   DS 3           ; 総再生時間（ティック）
ENG_LOOPT:   DS 3           ; ループの戻り先の時刻
ENG_LB:      DB 0
ENG_LP:      DW 0
ENG_MB:      DB 0
ENG_MUTEFM:  DW 0           ; bit0〜7：OPM#1 の ch0〜7、bit8〜15：OPM#2
ENG_MUTESSG: DB 0           ; bit0〜2
ENG_MUTEPCM: DB 0
ENG_MUTEPCM2: DB 0           ; 2ch目の PCM（画面は ENG_MUTEPCM の次にあるものとして読む）
ENG_PCMMAX:  DB 0           ; EMM の PCM の最大個数（0：まだ受け取っていない）
ENG_CPBASE:  DW 0           ; 印の置き場所の始まり（バンクRAM の中の 1KB 単位の位置）
ENG_CPMAX:   DB 0           ; 印を残せる数
ENG_CPI:     DB 0
ENG_CPT:     DS 3
ENG_KON:     DS 16          ; ch ごとのキーオン（OPM#1 の ch0〜7、OPM#2 の ch0〜7。0 ならキーオフ）
ENG_PCMNOW:  DB 0FFH        ; 鳴らしている PCM のスロット（$FF：なし）
ENG_PCM2NOW: DB 0FFH        ; 鳴らしている 2ch目の PCM のスロット（画面は1ch目・2ch目の順に並んでいるものとして読む）
ENG_TSLOT:   DB 0FFH        ; 試聴で鳴らしている PCM のスロット（$FF：なし）
ENG_TSLOT2:  DB 0FFH        ; 試聴で鳴らしている 2ch目の PCM のスロット
ENG_PCMVOL:  DB 0            ; 次に鳴らす PCM の音量の段（0〜21）
ENG_PCM2VOL: DB 0            ; 次に鳴らす 2ch目の PCM の音量の段（0〜21）
ENG_TLEFT:   DW 0           ; 試聴の残りティック数
ENG_PMCLK:   DB 0           ; 取りこぼしを前に測ったときの ENG_CLOCK の下位
ENG_TLCLK:   DB 0           ; 止めるまでのティック数を前に数えたときの ENG_CLOCK の下位
ENG_TLEFT2:  DW 0           ; 2ch目の PCM の残りティック数
; 2ch目の2つ目の音
ENG_TLEFT2B: DW 0           ; 2ch目の B の残りティック数
ENG_P2L:     DB 0           ; 鳴らす声（0＝$85 など、1＝$96 など）
ENG_P2LA:    DB 0FFH        ; 2ch目の A で鳴っている声（$FF：鳴っていない）
ENG_P2LB:    DB 0FFH        ; 2ch目の B で鳴っている声（$FF：鳴っていない）
ENG_P2BANK:  DB 0           ; A のスロットの GRAM のバンク
ENG_PCM2NOWB: DB 0FFH       ; B で鳴らしているスロット
ENG_PCMRATE: DB 0           ; EMM の PCM の周波数の番号（試聴に使う。曲の周波数が不明なときも）
ENG_P1R:     DB 0           ; 鳴らす PCM1 の周波数の番号
ENG_ISRSP:   DW 0           ; ティック割込みに入る前のスタック
ENG_INISR:   DB 0           ; 0 でない：ティック割込みの処理中（1：入ったときの遅れをまだ測っていない、2：測った）
ENG_TCNT:    DB 0           ; ティック割込みに入ったときの CTC ch2 のカウント
ENG_TCNT2:   DB 0           ; 外側が遅れを測る前に入った、入れ子のティック割込みのカウント
ENG_TDEFER:  DB 0           ; 1：ENG_TCNT2 をまだ測っていない
ENG_RXING:   DB 0           ; 0 でない：PC から受け取っている（ティック割込みは時刻だけ進める。X_RECV で立て、X_IDLE で下ろす）
ENG_ISKIP:   DB 0           ; 0 でない：次の負荷の表示の測りを飛ばす
; 負荷の表示（演奏を始めるたびに、最大と消えた数を0に戻す）。ENG_CTCLAST から ENG_ILOST はこの順に並べておく
ENG_CTCLAST: DB 0           ; 前にティック割込みに入ったときの CTC ch2 のカウント
ENG_ILATE:   DB 0           ; 今のティック割込みに入るまでの遅れ（64μs 単位）
ENG_IMAX:    DB 0           ; その最大
ENG_ILOST:   DB 0           ; 消えたティック割込みの数
ENG_LAGMAX:  DB 0           ; 処理が1ティックに収まらず、待たせたティック数の最大
; PCM の割込みの取りこぼし（ENG_PMEAS。演奏を始めるたびに ENG_PMT・ENG_PMS を0に戻す。この順に並べておく）
ENG_PMT:     DS 3           ; 2ch目の A が鳴っていた間の CTC ch2 のカウント（64μs）
ENG_PMS:     DS 3           ; その間に裏の DE が進んだ数（PCM の割込みの数）
ENG_PMOK:    DB 0           ; 1：前の番地とカウントを控えてある
ENG_PMCNT:   DB 0           ; 前の CTC ch2 のカウント
ENG_PMDE:    DW 0           ; 前の裏の DE
ENG_PMRATE:  DB 0           ; 測ったときの周波数の番号
; 約1秒ごとの区切り（ENG_PWT・ENG_PWS と ENG_PLT・ENG_PLS はこの順に並べておく）
ENG_PMPH:    DB 0           ; 2ティックに1回測るための数
ENG_PWN:     DB 0           ; 区切りの中の測った回数
ENG_PWT:     DW 0           ; 区切りの中の、2ch目の A が鳴っていた間のカウント（200ティックで約16000まで）
ENG_PWS:     DW 0           ; その間に裏の DE が進んだ数
ENG_PLT:     DS 3           ; 終わった区切りの分（画面が読む）
ENG_PLS:     DS 3
ENG_PLSEQ:   DB 0           ; 区切りが終わるたびに進める
; 取りこぼした分だけ読む位置を進める（ENG_SKIP）
ENG_SKD:     DB 0           ; このティックの間に 2ch目の A の読む位置が進んだ数
ENG_SKC:     DB 0           ; そのあいだの CTC ch2 のカウント
ENG_SKX:     DW 0           ; 取りこぼしの端数（1/定数 サンプル単位。符号付き）
ENG_SKN:     DB 0           ; 進める数
ENG_SKT:     DW 33*16,16,33*20,20,33*25,25,33*31,31   ; 周波数の番号ごとに 33 × 定数、定数
ENG_SKSTEP  EQU 4            ; 1回（2ティック）で進める数の上限
ENG_SKNEW:   DB 0           ; 前に測ってから鳴らし始めた音（PX_FLAGS と同じビット）
ENG_SKNEWX:  DB 0           ; そのうち今のティックで使う分
ENG_SKTOT:   DW 0           ; 進めた回数（調べ用）
ENG_XBANK:   DB 0
