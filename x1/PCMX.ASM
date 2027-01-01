; PCMX.ASM - PCM 2ch
;
; 1ch目は EMM（$0D03 を読むたびに番地が進む）、2ch目は GRAM（I/O の $4000〜$FFFF。裏の DE の番地を読んで進める）。
; 2ch目は2つの音（A・B）まで。B の次に読む GRAM の番地は裏の HL。B は A と同じバンクのスロットだけ（割込みの中でバンクを
; 切り替えないため）。割込みの中で、鳴っている音を音量の段の表に通して足し、あふれたら切って DAC に出す（
; 前は (1ch目 ＋ (A ＋ B) ÷ 2) ÷ 2 で、決まった割合で割っていた）。鳴っている音に合わせて CTC ch0 のベクタを切り替える。
; CTC ch0 とベクタは、必ず割込みを止めてから触る（PCM_DI）。割込みを許可したまま CTC ch0 をリセットすると、ちょうど ch0 の
; 割込みを受け付けようとしていたときに CTC が割込みの番地を出さなくなり、Z80 がでたらめな番地へ飛ぶ（実機で
; 起動し直したり固まったりした原因。起動し直したときのスタックで、ch0 をリセットした直後に割込みが入っていたことを確かめた）。
; 割込みの処理は裏レジスタを使う。裏の BC＝作業用（1ch目を読む直前に EMM のポートにする）、
; 裏の DE＝2ch目の A の次に読む GRAM の番地、裏の HL＝B の番地（B が鳴っていなければ作業用）。割込みの外では裏レジスタを使わないこと
; （LSX-Dodgers とキーボードの割込みが裏レジスタを壊さないことは、Y キーの試験で実機で確かめた）
; 使う側で用意するもの：PCM.ASM（PCM_CONST、PCM_TPAGE、PCM_DI）、EMM.ASM（EMM_SETADR）、X1IO.ASM

IO_GBANK    EQU 1FD0H       ; GRAM のバンク（bit4）。ほかのビットは画面の表示モードなので、起動したときに読んだ値（PX_GBASE）のまま書く
IO_PALB     EQU 1000H       ; グラフィックのパレット（青・赤・緑）
IO_PALR     EQU 1100H
IO_PALG     EQU 1200H

; ---- 割込み ----
; どの割込みも、鳴っている音ごとに波形の値を音量の段の表（PCM.ASM の PCM_TBLINIT が作る。段の音量 × マスターの音量、
; 符号付き）に通して足し、1つ足すたびにあふれたら最大（最小）の値で止め、最後に $80 を足して DAC に出す。
; 足す順は、2ch目の B、2ch目の A、1ch目（X21Synth も同じ順にする）。表のページは LD H,n の n を PX_PREP が書き換える。
; 裏の BC は、1ch目を読む直前に EMM のポートにする（終わりに戻さない。2ch目だけ・3つの割込みで 10 クロック減る）
; PCM1 だけ（受け付けを含め約118クロック）
PX_ISR1:
        EX AF,AF'
        EXX
        LD BC,IO_EMM_D
        IN L,(C)            ; 1ch目（EMM）
PX_1_P1:
        LD H,0              ; 1ch目の表のページ（書き換える）
        LD A,(HL)
PX_1_9:
        LD BC,IO_LPT        ; 戻す分（PX_R）があるときは JP PX_RADD に書き換える（PX_SETV）
        XOR 80H
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI

; 2ch目の A だけ（約122クロック）
PX_ISR2:
        EX AF,AF'
        EXX
        LD B,D
        LD C,E
        IN L,(C)            ; 2ch目（GRAM）の A
        INC DE
PX_2_PA:
        LD H,0              ; A の表のページ（書き換える）
        LD A,(HL)
PX_2_9:
        LD BC,IO_LPT
        XOR 80H
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI

; 1ch目と 2ch目の A（約170クロック）
PX_ISR12:
        EX AF,AF'
        EXX
        LD BC,IO_EMM_D
        IN L,(C)            ; 1ch目
PX_12_P1:
        LD H,0
        LD A,(HL)
        LD B,D
        LD C,E
        IN L,(C)            ; 2ch目の A
        INC DE
PX_12_PA:
        LD H,0
        ADD A,(HL)
        JP PE,PX_12_S
PX_12_9:
        LD BC,IO_LPT
        XOR 80H
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI
PX_12_S:                    ; あふれた：符号のビットが立っていれば本当は正（$7F）、立っていなければ負（$80）
        LD A,7FH
        JP M,PX_12_9
        INC A
        JP PX_12_9

; 2ch目の A と B（約197クロック）。B の次に読む GRAM の番地は裏の HL（表を引く間だけスタックに積む）
PX_ISR2B:
        EX AF,AF'
        EXX
        LD B,H
        LD C,L
        IN A,(C)            ; 2ch目の B
        INC HL
        PUSH HL
        LD L,A
PX_2B_PB:
        LD H,0              ; B の表のページ（書き換える）
        LD A,(HL)
        LD B,D
        LD C,E
        IN L,(C)            ; 2ch目の A
        INC DE
PX_2B_PA:
        LD H,0
        ADD A,(HL)
        JP PE,PX_2B_S
PX_2B_9:
        POP HL
PX_2B_O:
        LD BC,IO_LPT
        XOR 80H
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI
PX_2B_S:
        LD A,7FH
        JP M,PX_2B_9
        INC A
        JP PX_2B_9

; 1ch目と 2ch目の A と B（約240クロック。15.625kHz の間隔（256）にはほぼ収まらない。PCM を3つ鳴らすのは 12.5kHz まで）
PX_ISR12B:
        EX AF,AF'
        EXX
        LD B,H
        LD C,L
        IN A,(C)            ; 2ch目の B
        INC HL
        PUSH HL
        LD L,A
PX_12B_PB:
        LD H,0
        LD A,(HL)
        LD B,D
        LD C,E
        IN L,(C)            ; 2ch目の A
        INC DE
PX_12B_PA:
        LD H,0
        ADD A,(HL)
        JP PE,PX_12B_S1
PX_12B_1:
        LD BC,IO_EMM_D
        IN L,(C)            ; 1ch目
PX_12B_P1:
        LD H,0
        ADD A,(HL)
        JP PE,PX_12B_S2
PX_12B_9:
        POP HL
PX_12B_O:
        LD BC,IO_LPT
        XOR 80H
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI
PX_12B_S1:
        LD A,7FH
        JP M,PX_12B_1
        INC A
        JP PX_12B_1
PX_12B_S2:
        LD A,7FH
        JP M,PX_12B_9
        INC A
        JP PX_12B_9

; ---- 止めた音を中央へ戻す----
; 鳴っている音を途中で止めると、DAC の値がその音の分だけ一気に跳び「ブツ」と鳴る（たとえば、PCM1 のベースを
; ノートオフで波形の途中で止めるとき）。止めるときに、その音が足していた値（表を通したあと。符号付き）を PX_R に足しておき、
; 割込みの終わりで PX_R を混ぜた値に足してから、1サンプルに1ずつ 0 へ近づける（PX_REL）。PX_R が 0 でない間だけ、
; 割込みの「LD BC,IO_LPT」を「JP PX_RADD」に書き換える（同じ 10 クロック）。止めた音を外すのと同じ瞬間に戻し始めるため、
; PX_R に足すのも書き換えるのも、割込みの処理を切り替えるとき（PX_SETV）に、これから使う割込みの1か所だけにする
; （前に足すと、切り替えるまでの数サンプル、止める音と戻す分が重なった）。0 になったら PX_RADD が5か所とも元に戻す
; （割込みの中なので、止めたまま書き換える）。鳴っている音がなくなったときは PX_ISR0 で PX_R だけを出し、0 になったら
; ティックの処理が CTC ch0 を止める（PX_RTICK）
PX_ISR0:
        EX AF,AF'
        EXX
        LD C,0
        LD A,(PX_R)
        OR A
        JR NZ,PX_RADD_E
        JR PX_RADD_8
; A = 混ぜた値（符号付き）。裏の DE・HL は保つ（約90クロック）
PX_RADD:
        LD C,A
        LD A,(PX_R)
        OR A
        JR Z,PX_RADD_Z
PX_RADD_E:
        LD B,A              ; このサンプルに足す分
        JP M,PX_RADD_N
        DEC A
        JR PX_RADD_1
PX_RADD_N:
        INC A
PX_RADD_1:
        LD (PX_R),A
        LD A,B
        ADD A,C
        JP PE,PX_RADD_V
PX_RADD_8:
        XOR 80H
        LD BC,IO_LPT
        OUT (C),A
        EXX
        EX AF,AF'
        EI
        RETI
PX_RADD_V:
        LD A,7FH
        JP M,PX_RADD_8
        INC A
        JR PX_RADD_8
PX_RADD_Z:                  ; 戻し終えた：元の割込みに戻す
        CALL PX_ROFF
        LD A,C
        JR PX_RADD_8
; ティック割込みの中なら割込みを許す（メインの処理からなら PX_BEGIN が止めたまま。A は保つ）
PX_REI:
        PUSH AF
        LD A,(ENG_INISR)
        OR A
        JR Z,PX_REI_9
        EI
PX_REI_9:
        POP AF
        RET
; 元に戻す（割込みを止めて呼ぶ。A を壊す）
PX_ROFF:
        PUSH HL
        LD A,01H            ; LD BC,
        LD HL,IO_LPT
        LD (PX_1_9),A
        LD (PX_1_9+1),HL
        LD (PX_2_9),A
        LD (PX_2_9+1),HL
        LD (PX_12_9),A
        LD (PX_12_9+1),HL
        LD (PX_2B_O),A
        LD (PX_2B_O+1),HL
        LD (PX_12B_O),A
        LD (PX_12B_O+1),HL
        POP HL
        RET
; A = 止める音（PX_FLAGS のビット）。鳴っていれば、その音の次の値を表に通して PX_RC に足す（あふれたら切る。
; PX_SETV が PX_R に足す）。1ch目は EMM を1つ読み、2ch目は裏の DE（A）・HL（B）の番地の GRAM を読む。
; PX_BEGIN のあと、音量の表のページを書き換える（PX_PREP）前に呼ぶ（A を壊す）
PX_REL:
        PUSH BC
        PUSH DE
        PUSH HL
        LD HL,PX_FLAGS
        AND (HL)
        JR Z,PX_REL_9
        LD E,A
        LD A,(PX_RC)
        LD D,A
        BIT 0,E
        JR Z,PX_REL_2
        LD BC,IO_EMM_D      ; 1回の IN なので割込みを止めなくてよい
        IN L,(C)
        LD A,(PX_1_P1+1)
        CALL PX_RSUM
PX_REL_2:
        BIT 1,E
        JR Z,PX_REL_3
        DI
        EXX
        LD B,D
        LD C,E
        IN A,(C)
        EXX
        CALL PX_REI
        LD L,A
        LD A,(PX_2_PA+1)
        CALL PX_RSUM
PX_REL_3:
        BIT 2,E
        JR Z,PX_REL_4
        DI
        EXX
        LD B,H
        LD C,L
        IN A,(C)
        EXX
        CALL PX_REI
        LD L,A
        LD A,(PX_2B_PB+1)
        CALL PX_RSUM
PX_REL_4:
        LD A,D
        LD (PX_RC),A
PX_REL_9:
        POP HL
        POP DE
        POP BC
        RET
; D ＝ D ＋ 表（ページ A）の L 番目（あふれたら切る）
PX_RSUM:
        LD H,A
        LD A,D
        ADD A,(HL)
        JP PO,PX_RSUM_1
        LD A,7FH
        JP M,PX_RSUM_1
        INC A
PX_RSUM_1:
        LD D,A
        RET
; ティックの処理から呼ぶ：鳴っている音がなく、PX_ISR0 で PX_R を出し終えたら CTC ch0 を止める（A, BC, DE, HL を壊す）
PX_RTICK:
        LD A,(PX_FLAGS)
        OR A
        RET NZ
        LD HL,(VEC_CTC0)
        LD DE,PX_ISR0
        SBC HL,DE           ; CY は OR A で 0
        RET NZ
        LD A,(PX_R)
        OR A
        RET NZ
        DI
        LD A,(PX_RATE)
        CALL PX_UPDATE
        EI
        RET

; ---- 鳴らす・止める ----
; 割込みを止める時間を短くする（前は割込みを止めたまま割込みの処理を選び直し、約680クロック
; かかって、PCM の割込み（15.625kHz で 256クロックごと）を取りこぼしていた）：割込みの処理（ベクタ）と音量の表のページは、
; 割込みを許したまま先に選んでおき（PX_PREP）、割込みを止めるのは、裏のレジスタ・GRAM のバンク・PX_FLAGS・ベクタを
; 書き換える間だけにする。ティック割込みの中からの呼び出しは、ほかの呼び出しと重ならない（メインの処理からの呼び出しは、
; 初めから終わりまで割込みを止める。PX_BEGIN）ので、選んだものが途中で古くなることはない。音量の表のページは割込みを
; 許したまま書くので、ベクタを書き換える前の1〜2サンプルが新しい音量になることがある（聞こえない）。
; 周波数が変わるとき（CTC ch0 を設定し直す）と全部止まるときは、割込みを止めてから選ぶ（PX_UPDATE）

; メインの処理から呼ばれたら（ENG_INISR が 0）、ここで割込みを止める。PX_END で元に戻す（A を壊す）
PX_BEGIN:
        LD A,(ENG_INISR)
        OR A
        RET NZ
        CALL PCM_DI
        LD (PX_IE),A
        RET
; 割込みを止めた所の終わり：ティック割込みの中なら割込みを許す。メインの処理からなら PX_BEGIN の前に戻す（A を壊す）
PX_END:
        LD A,(ENG_INISR)
        OR A
        JR Z,PX_END_1
        EI
        RET
PX_END_1:
        LD A,(PX_IE)
        OR A
        RET Z
        XOR A
        LD (PX_IE),A
        EI
        RET

; 1ch目を鳴らし始める（A = 周波数の番号、E:H:L = EMM のアドレス、C = 音量の段 0〜6。BC, D, HL を壊す）
PX_START1:
        LD D,A
        LD A,C
        LD (PX_VOL1),A
        CALL PX_BEGIN
        LD A,1              ; 鳴っている音を止めて鳴らし直すときも、止めた音を中央へ戻す
        CALL PX_REL
        LD A,(PX_FLAGS)
        OR 1
        LD C,A
        LD A,(PX_RATE)
        CP D
        JR NZ,PX_START1_S
        LD A,C
        CALL PX_PREP
        DI
        LD BC,IO_EMM_L      ; EMM のアドレス（EMM_SETADR と同じ）
        OUT (C),L
        INC C
        OUT (C),H
        INC C
        OUT (C),E
        CALL PX_SETV
        LD A,(PX_NFLAGS)
        LD (PX_FLAGS),A
        JP PX_END
PX_START1_S:                ; 周波数が変わる：割込みを止めてから選ぶ
        DI
        CALL EMM_SETADR
        LD A,C
        LD (PX_FLAGS),A
        LD A,D
        CALL PX_UPDATE
        JP PX_END

; 2ch目を鳴らし始める（A = 周波数の番号、B = GRAM のバンク 0／1、HL = GRAM の番地、C = 音量の段 0〜6。BC, D, HL を壊す）
PX_START2:
        LD D,A
        LD A,C
        LD (PX_VOL2),A
        CALL PX_BEGIN
        PUSH DE
        LD A,B              ; $1FD0 に書く値（PX_SETGB と同じ）
        RLCA
        RLCA
        RLCA
        RLCA
        LD C,A
        LD A,(PX_GBASE)
        OR C
        LD E,A
        LD A,1
        LD (PX_GWROTE),A
        LD (PX_MARK),A      ; 取りこぼしの測りに、裏の DE が飛んだことを知らせる（ENG_PMEAS）
        LD A,(PX_FLAGS)
        OR 2
        LD C,A
        LD A,(PX_RATE)
        CP D
        JR NZ,PX_START2_S
        LD A,C
        CALL PX_PREP
        DI
        PUSH HL             ; 裏の DE に GRAM の番地
        EXX
        POP DE
        EXX
        LD BC,IO_GBANK
        OUT (C),E
        CALL PX_SETV
        LD A,(PX_NFLAGS)
        LD (PX_FLAGS),A
        POP DE
        JP PX_END
PX_START2_S:
        DI
        PUSH HL
        EXX
        POP DE
        EXX
        LD A,C
        LD (PX_FLAGS),A
        LD BC,IO_GBANK
        OUT (C),E
        POP DE
        LD A,D
        CALL PX_UPDATE
        JP PX_END

; 2ch目の2つ目の音（B）を鳴らし始める（A = 周波数の番号、HL = GRAM の番地（A と同じバンク）、C = 音量の段。
; 2ch目の1つ目（A）が鳴っていること。BC, D, HL を壊す）
PX_START2B:
        LD D,A
        LD A,C
        LD (PX_VOLB),A
        CALL PX_BEGIN
        LD A,(PX_FLAGS)
        OR 4
        LD C,A
        LD A,(PX_RATE)
        CP D
        JR NZ,PX_START2B_S
        LD A,C
        CALL PX_PREP
        DI
        PUSH HL             ; 裏の HL に GRAM の番地
        EXX
        POP HL
        EXX
        CALL PX_SETV
        LD A,(PX_NFLAGS)
        LD (PX_FLAGS),A
        JP PX_END
PX_START2B_S:
        DI
        PUSH HL
        EXX
        POP HL
        EXX
        LD A,C
        LD (PX_FLAGS),A
        LD A,D
        CALL PX_UPDATE
        JP PX_END

; 2ch目の1つ目（A）が終わったとき、2つ目（B）を A に移す（B の番地を裏の DE へ。レジスタは保つ）
PX_MOVEB:
        PUSH AF
        PUSH BC
        PUSH DE
        PUSH HL
        CALL PX_BEGIN
        LD A,2              ; A を止める：中央へ戻す
        CALL PX_REL
        LD A,1
        LD (PX_MARK),A
        LD A,(PX_VOLB)      ; B の音量の段も A へ
        LD (PX_VOL2),A
        LD A,(PX_FLAGS)
        AND 0FBH
        CALL PX_PREP
        DI
        EXX
        LD D,H
        LD E,L
        EXX
        CALL PX_SETV
        LD A,(PX_NFLAGS)
        LD (PX_FLAGS),A
        CALL PX_END
        POP HL
        POP DE
        POP BC
        POP AF
        RET

; 1ch目・2ch目・両方を止める（レジスタは保つ）
PX_STOP1:
        PUSH AF
        LD A,0FEH
        JR PX_STOP
PX_STOP2:
        PUSH AF
        LD A,0F9H           ; 2ch目（A と B）
        JR PX_STOP
PX_STOP2B:
        PUSH AF
        LD A,0FBH           ; 2ch目の B だけ
        JR PX_STOP
PX_STOPALL:
        PUSH AF
        XOR A
PX_STOP:
        PUSH BC
        PUSH DE
        PUSH HL
        LD D,A
        CALL PX_BEGIN
        LD A,D
        OR A
        JR Z,PX_STOP_A
        CPL                 ; 止める音を中央へ戻す
        CALL PX_REL
        JR PX_STOP_0
PX_STOP_A:                  ; 全部止める：戻さない
        DI
        LD (PX_R),A
        LD (PX_RC),A
        CALL PX_ROFF
PX_STOP_0:
        LD A,(PX_FLAGS)
        AND D
        JR Z,PX_STOP_S
        CALL PX_PREP
        DI
        CALL PX_SETV
        LD A,(PX_NFLAGS)
        LD (PX_FLAGS),A
        JR PX_STOP_1
PX_STOP_S:                  ; 全部止まる：割込みを止めてから CTC ch0 を止める
        DI
        LD (PX_FLAGS),A
        CALL PX_RACC        ; 戻す分があれば、PX_ISR0 で出し終えるまで動かしておく（PX_RTICK が止める）
        JR Z,PX_STOP_S2
        LD HL,PX_ISR0
        LD (VEC_CTC0),HL
        JR PX_STOP_1
PX_STOP_S2:
        LD A,(PX_RATE)
        CALL PX_UPDATE
PX_STOP_1:
        CALL PX_END
        POP HL
        POP DE
        POP BC
        POP AF
        RET

; 割込みを止めた状態で呼ぶ。PX_FLAGS と音量に合わせてベクタを選び、CTC ch0 を動かすか止める（A = 周波数の番号。A, BC, HL を壊す）
PX_UPDATE:
        LD C,A
        LD A,(PX_FLAGS)
        OR A
        JP Z,PX_UPDATE_OFF
        CALL PX_PREP
        CALL PX_SETV
        LD A,(PX_RATE)      ; 同じ周波数で動いていれば、そのまま
        CP C
        RET Z
        LD A,C
        LD (PX_RATE),A
        LD HL,PCM_CONST
        ADD A,L
        LD L,A
        JR NC,PX_UPDATE_2
        INC H
PX_UPDATE_2:
        LD H,(HL)           ; 定数
        LD BC,IO_CTC0
        LD A,03H            ; リセットしてから
        OUT (C),A
        LD A,87H            ; 割込みあり、タイマ、プリスケーラ16、定数が続く
        OUT (C),A
        OUT (C),H
        RET

; A = これからの PX_FLAGS（0 でない）と音量に合わせて、音量の表のページを書き、割込みの処理を選んで PX_NVEC に置く。
; A は PX_NFLAGS に控える（割込みを許したままでよい。A を壊す）
PX_PREP:
        PUSH BC
        PUSH DE
        PUSH HL
        LD (PX_NFLAGS),A
        LD C,A
        LD A,(PX_VOL1)      ; 表のページを書き込む
        CALL PX_PAGE
        LD (PX_1_P1+1),A
        LD (PX_12_P1+1),A
        LD (PX_12B_P1+1),A
        LD A,(PX_VOL2)
        CALL PX_PAGE
        LD (PX_2_PA+1),A
        LD (PX_12_PA+1),A
        LD (PX_2B_PA+1),A
        LD (PX_12B_PA+1),A
        LD A,(PX_VOLB)
        CALL PX_PAGE
        LD (PX_2B_PB+1),A
        LD (PX_12B_PB+1),A
        LD A,C              ; 割込みの処理と書き換える所：PX_VTBL ＋ (PX_FLAGS − 1) × 4
        DEC A
        ADD A,A
        ADD A,A
        LD HL,PX_VTBL
        ADD A,L
        LD L,A
        JR NC,PX_PREP_C
        INC H
PX_PREP_C:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD (PX_NVEC),DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD (PX_NSITE),DE
        POP HL
        POP DE
        POP BC
        RET
; 割込みを止めて呼ぶ。PX_PREP が選んだ割込みの処理にする。戻す分があれば、その割込みを PX_RADD に飛ぶように書き換える
; （A, DE, HL を壊す。BC は保つ）
PX_SETV:
        LD HL,(PX_NVEC)
        LD (VEC_CTC0),HL
        CALL PX_RACC
        RET Z
        LD HL,(PX_NSITE)
        LD DE,PX_RADD
        LD (HL),0C3H        ; JP
        INC HL
        LD (HL),E
        INC HL
        LD (HL),D
        RET
; 割込みを止めて呼ぶ。PX_R ＝ PX_R ＋ PX_RC（あふれたら切る）、PX_RC ＝ 0。A ＝ PX_R（0 なら Z。HL を壊す）
PX_RACC:
        LD HL,PX_RC
        LD A,(PX_R)
        ADD A,(HL)
        JP PO,PX_RACC_1
        LD A,7FH
        JP M,PX_RACC_1
        INC A
PX_RACC_1:
        LD (HL),0
        LD (PX_R),A
        OR A
        RET
; 音量の段 A（0〜21）→ 表のページ（A, を壊す。HL は保つ）
PX_PAGE:
        PUSH HL
        LD HL,PCM_TPAGE
        ADD A,L
        LD L,A
        JR NC,PX_PAGE_1
        INC H
PX_PAGE_1:
        LD A,(HL)
        POP HL
        RET

; PX_FLAGS（bit0：1ch目、bit1：2ch目の A、bit2：B。B は A があるときだけ）→ 割込みの処理と、戻す分を足すときに書き換える所
PX_VTBL:    DW PX_ISR1,PX_1_9,PX_ISR2,PX_2_9,PX_ISR12,PX_12_9,PX_ISR2B,PX_2B_O,PX_ISR12B,PX_12B_O,PX_ISR2B,PX_2B_O,PX_ISR12B,PX_12B_O

; 全部止まった：鳴っていた PCM を止めたときだけ、DAC を無音（$80）にする。もともと止まっていたとき（起動したときなど）は
; DAC に書かない。電源を入れた直後の DAC は $00 のあたりにいて、いきなり $80 を書くと「ブツっ」と鳴るため。
; 最初に PCM を鳴らし始めたときに $80 のあたりへ跳ぶ。起動したときのジングル（JINGLE.ASM）で、これを済ませておく
PX_UPDATE_OFF:
        LD A,(PX_RATE)
        INC A               ; $FF（止まっていた）なら 0
        LD A,0FFH
        LD (PX_RATE),A
        LD BC,IO_CTC0
        LD A,03H
        OUT (C),A
        RET Z
        LD BC,IO_LPT
        LD A,80H
        OUT (C),A
        RET

; GRAM を画面に映らないようにする（グラフィックのパレットを0に）／元に戻す（標準の値）
PX_HIDEGRAM:
        XOR A
        LD D,A
        LD E,A
        LD H,A
        JR PX_PAL
PX_SHOWGRAM:
        LD D,0AAH
        LD E,0CCH
        LD H,0F0H
PX_PAL:
        LD BC,IO_PALB
        OUT (C),D
        LD B,IO_PALR/256
        OUT (C),E
        LD B,IO_PALG/256
        OUT (C),H
        LD A,(PX_GWROTE)    ; $1FD0 に書いたことがあれば、GRAM のバンク0に戻す
        OR A
        RET Z
        XOR A
        JP PX_SETGB

; PCM2 を置く GRAM（2バンク、I/O の $4000〜$FFFF）を0で消す。バンク0に戻して終わる。
; この起動で PCM2 を使っていなくても消す（IPL リセットでは GRAM の中身が残るので、前に使った波形が残っていることがある）
PX_CLRGRAM:
        LD A,1
        CALL PX_SETGB
        CALL PX_CLRGRAM_1
        XOR A
        CALL PX_SETGB
PX_CLRGRAM_1:
        LD BC,4000H
        LD E,0
PX_CLRGRAM_2:
        OUT (C),E
        INC C
        JR NZ,PX_CLRGRAM_2
        INC B
        JR NZ,PX_CLRGRAM_2
        RET

; 起動したときに $1FD0 を読んで控える（X1turbo Z は読める。bit0＝高解像度、bit2＝漢字の行など）
PX_READGB:
        LD BC,IO_GBANK
        IN A,(C)
        AND 0EFH
        LD (PX_GBASE),A
        RET

; GRAM のバンク A（0／1）を選ぶ。$1FD0 には (A × 16) OR PX_GBASE を書く（A を壊す）
; $1FD0 のほかのビットは画面の表示モード（高解像度など）で、0 で書くと表示が変わる（実機）
PX_SETGB:
        PUSH BC
        RLCA
        RLCA
        RLCA
        RLCA
        LD C,A
        LD A,(PX_GBASE)
        OR C
        LD BC,IO_GBANK
        OUT (C),A
        LD A,1
        LD (PX_GWROTE),A
        POP BC
        RET

PX_VOL1:    DB 0            ; 1ch目・2ch目の音量の段（0〜6）
PX_VOL2:    DB 0
PX_VOLB:    DB 0            ; 2ch目の B の音量の段（前は A と同じ段を使っていた）
PX_FLAGS:   DB 0            ; bit0：1ch目が鳴っている、bit1：2ch目が鳴っている、bit2：2ch目の2つ目の音も鳴っている
PX_IE:      DB 0            ; 1：PX_BEGIN が割込みを止めた（PX_END で許す）
PX_NVEC:    DW 0            ; PX_PREP が選んだ割込みの処理
PX_NSITE:   DW PX_1_9       ; その割込みの、戻す分を足すときに書き換える所
PX_NFLAGS:  DB 0            ; そのときの PX_FLAGS
PX_R:       DB 0            ; 止めた音を中央へ戻す分（符号付き。PX_RADD）
PX_RC:      DB 0            ; これから PX_R に足す分（PX_REL が出し、PX_SETV が足す）
PX_MARK:    DB 0            ; 1：裏の DE を書き換えた（ENG_PMEAS が下ろす）
PX_RATE:    DB 0FFH         ; CTC ch0 の周波数の番号（$FF：止まっている）
PX_GBASE:   DB 0            ; $1FD0 に書くときの bit4 以外の値
PX_GWROTE:  DB 0            ; 1：$1FD0 に書いたことがある
