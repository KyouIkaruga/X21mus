; PCM.ASM - PCM の周波数の表、音量の段の表、割込みを止める処理（鳴らす割込みは PCMX.ASM）

PCM_PROGEND EQU 0AC00H      ; $8000 からのプログラムはここより前で終わること（音量の段の表の最初のページ）

; 周波数の番号 0〜3 → CTC ch0 の定数（4MHz ÷ 16 ÷ 定数）
PCM_CONST:  DB 16,20,25,31
; 長さ E:H:L のサンプルを周波数の番号 A で鳴らすティック数 → HL（切り捨てて1を引く、0 なら 1。波形の終わりより先は読まない）。
; 1ティック（CTC ch3、4MHz ÷ 256 ÷ 78、約4.992ms）は PCM の割込み 1248 ÷ 定数 回（12.5kHz で 62.4）なので、
; ティック数 ＝ 長さ × 定数 ÷ 1248（前は 1ティックのサンプル数を切り捨てて 62 などで割っていたので、取りこぼした分を
; 進めると波形の終わりを越えて次のスロットを読み、「ブツ」と鳴った）。そこから1ティック引く：鳴らし始めと止めるのは
; ティックの処理の中なので、処理が遅れたティックで止めると、その分長く鳴る（実機のある曲で約0.55ティック。波形の
; 終わりの 10ms の無音が少し短くなるだけ）。AF, BC, DE を壊す
PCM_TICKS:
        PUSH HL
        LD HL,PCM_CONST
        AND 3
        ADD A,L
        LD L,A
        JR NC,PCM_TICKS_1
        INC H
PCM_TICKS_1:
        LD B,(HL)           ; B = 定数（足す回数）
        POP HL
        LD (PCM_TLEN),HL
        LD A,E
        LD (PCM_TLEN+2),A
        LD HL,0             ; D:E:H:L = 長さ × 定数
        LD D,L
        LD E,L
PCM_TICKS_2:
        PUSH BC
        LD BC,(PCM_TLEN)
        ADD HL,BC
        LD A,(PCM_TLEN+2)
        ADC A,E
        LD E,A
        JR NC,PCM_TICKS_3
        INC D
PCM_TICKS_3:
        POP BC
        DJNZ PCM_TICKS_2
        LD B,5              ; ÷ 32
PCM_TICKS_4:
        SRL D
        RR E
        RR H
        RR L
        DJNZ PCM_TICKS_4
        LD C,39             ; ÷ 39（32 × 39 ＝ 1248）
        CALL X_DIV8
        LD A,H
        OR L
        JR Z,PCM_TICKS_5
        DEC HL              ; 1ティック短く
        LD A,H
        OR L
        RET NZ
PCM_TICKS_5:
        INC L
        RET
PCM_TLEN:   DS 3

; ---- 音量の段の表----
; 段0〜21（1dB 刻み）の表を1ページずつ置く。表の値 ＝ (波形の値 − $80) × 段の音量 × マスターの音量（符号付き。あふれたら
; $7F／$80）。マスターの音量は 値 ÷ 64 倍（曲データの先頭部分。64 で、段0 の最大の振幅の音1つが DAC いっぱい）。
; $B2〜$BF は展開用のバッファ（ZX_BUF）と同じ場所なので、読み込み・受け取り・保存で使ったら PCM_TDIRTY を立て、
; 鳴らす前に PCM_TBLINIT で作り直す。$B0・$B1 は前の PCM2 の名前、$CD は前の PCM1 の名前、$C2 は前の何も変えない表の場所
; （$AA・$AB はプログラムの場所として空けてある）
PCM_TPAGE:  DB 0B1H,0CDH,0ACH,0ADH,0AEH,0AFH,0B0H,0B2H,0B3H,0B4H,0B5H,0B6H,0B7H,0B8H,0B9H,0BAH,0BBH,0BCH,0BDH,0BEH,0BFH,0C2H
; 段ごとの音量 × 4096（10 ^ (−段 ÷ 20)）
PCM_RATIO:  DW 4096,3651,3254,2900,2584,2303,2053,1830,1631,1453,1295,1154,1029,917,817,728,649,579,516,460,410,365
PCM_MASTER: DB 32           ; マスターの音量（曲データの先頭部分から）
PCM_TDIRTY: DB 1            ; 1：表を作り直す

; 表を作り直す（PCM_TDIRTY が立っていれば。鳴っている音がないときに、割込みの外から呼ぶ。約0.1秒。AF, BC, DE, HL を壊す）
PCM_TBLINIT:
        LD A,(PCM_TDIRTY)
        OR A
        RET Z
        XOR A
        LD (PCM_TDIRTY),A
        LD (PCM_TSTG),A
PCM_TBL_1:
        LD A,(PCM_TSTG)     ; f = 段の音量 × マスターの音量 ÷ 1024（8.8 の固定小数点で、波形の値1つあたりの増え方）
        ADD A,A
        LD L,A
        LD H,0
        LD DE,PCM_RATIO
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD A,(PCM_MASTER)
        CALL PCM_MUL16      ; C:HL = 段の音量 × マスターの音量
        LD D,C
        LD E,H
        SRL D
        RR E
        SRL D
        RR E
        LD (PCM_TF),DE
        LD A,(PCM_TSTG)     ; 表のページ
        LD HL,PCM_TPAGE
        ADD A,L
        LD L,A
        JR NC,PCM_TBL_2
        INC H
PCM_TBL_2:
        LD A,(HL)
        LD (PCM_TPG),A
        ; 上の半分（$80〜$FF）：y = 0.5 から f ずつ増やす。C:H:L が y（8.8 に上の1バイトを足したもの）
        LD C,0
        LD HL,0080H
        LD A,80H
        LD (PCM_TX),A
PCM_TBL_3:
        CALL PCM_TPUT
        LD DE,(PCM_TF)
        ADD HL,DE
        JR NC,PCM_TBL_4
        INC C
PCM_TBL_4:
        LD A,(PCM_TX)
        INC A
        LD (PCM_TX),A
        JR NZ,PCM_TBL_3
        ; 下の半分（$7F〜$00）：y = 0.5 − f から f ずつ減らす
        LD C,0
        LD HL,0080H
        LD A,7FH
        LD (PCM_TX),A
PCM_TBL_5:
        LD DE,(PCM_TF)
        OR A
        SBC HL,DE
        JR NC,PCM_TBL_6
        DEC C
PCM_TBL_6:
        CALL PCM_TPUT
        LD A,(PCM_TX)
        SUB 1
        LD (PCM_TX),A
        JR NC,PCM_TBL_5
        LD HL,PCM_TSTG
        INC (HL)
        LD A,(HL)
PCM_TBL_N:
        CP 22               ; ジングル（JINGLE.ASM）は、使う段だけ作るように 22 を書き換える（終わると元に戻る）
        JR NZ,PCM_TBL_1
        RET

; 表の PCM_TX 番目に、y（C:H）を −128〜127 に収めて置く（BC, HL は保つ。A, DE を壊す）
PCM_TPUT:
        LD A,C
        OR A
        JR NZ,PCM_TPUT_2
        LD A,H              ; 0〜255：127 より大きければ 127
        CP 80H
        JR C,PCM_TPUT_9
        LD A,7FH
        JR PCM_TPUT_9
PCM_TPUT_2:
        INC A
        JR NZ,PCM_TPUT_3
        LD A,H              ; −256〜−1：−128 より小さければ −128
        CP 80H
        JR NC,PCM_TPUT_9
        LD A,80H
        JR PCM_TPUT_9
PCM_TPUT_3:
        BIT 7,C
        LD A,7FH
        JR Z,PCM_TPUT_9
        LD A,80H
PCM_TPUT_9:
        LD E,A
        LD A,(PCM_TPG)
        LD D,A
        LD A,(PCM_TX)
        PUSH HL
        LD L,A
        LD H,D
        LD (HL),E
        POP HL
        RET

; DE × A → C:HL（B を壊す。A は保つ）
PCM_MUL16:
        LD HL,0
        LD C,L
        LD B,8
PCM_MUL16_1:
        ADD HL,HL
        RL C
        RLCA
        JR NC,PCM_MUL16_2
        ADD HL,DE
        JR NC,PCM_MUL16_2
        INC C
PCM_MUL16_2:
        DJNZ PCM_MUL16_1
        RET

PCM_TSTG:   DB 0
PCM_TF:     DW 0
PCM_TPG:    DB 0
PCM_TX:     DB 0

; 割込みを止め、もとが許可されていたかを返す（A = 1：許可されていた、0：止まっていた。F を壊す）
; LD A,I の P/V が割込みの状態。NMOS の Z80 は LD A,I の途中に割込みが入ると 0 と読めることがあるので、2回読む
PCM_DI:
        LD A,I
        JP PE,PCM_DI_1
        LD A,I
        JP PE,PCM_DI_1
        DI
        XOR A
        RET
PCM_DI_1:
        DI
        LD A,1
        RET
