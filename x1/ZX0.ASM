; ZX0.ASM - ZX0（版2の形式）の展開。バンクRAM の中で展開する
;
; ZX0 の形式の決まりに沿って自作したもの。圧縮データも展開先もバンクRAM にあり、同じ窓（$0000-$7FFF）
; からしか見えないので、圧縮データは ZX_BUF〜$BFFF のバッファに少しずつ写してから読む（ZX_FILL）。
; 展開先のバンクは窓に出したまま。バンクごとに別々に圧縮してあるので、すでに展開した部分の写しは同じバンクの中で済む。
; 読みかけの bit は A に持つ（A を他に使わない）。演奏を止めてから呼ぶこと。
;
; 使う側で用意するもの：ZX_BUF（$8000〜$BFFF の中の番地。$C000 の手前まで使う。終わりは H の bit6 で見る）

; 1つのバンク分を展開する
; 入力: HL = バッファの中の今の位置（最初は ZX_FILL で作る）、DE = 展開先（窓の中の番地）
;       ZX_OBANK = 展開先のバンク（窓に出しておく）、ZX_IBANK・ZX_IPTR = 次にバッファへ写す圧縮データの位置
; 出力: HL = 次のバンクの圧縮データの、バッファの中の位置、DE = 展開した終わりの次
ZX_DEC:
        LD BC,1
        LD (ZX_LAST),BC
        LD A,80H
ZX_LIT:
        CALL ZX_GAMMA       ; そのまま写すバイト数
        CALL ZX_LDIR
        ADD A,A
        JR NZ,ZX_DEC_1
        CALL ZX_NEXT
ZX_DEC_1:
        JR C,ZX_NEW
        CALL ZX_GAMMA       ; 前と同じ距離から写す
        CALL ZX_COPY
        ADD A,A
        JR NZ,ZX_DEC_2
        CALL ZX_NEXT
ZX_DEC_2:
        JR NC,ZX_LIT
ZX_NEW:
        CALL ZX_GAMMAI      ; 新しい距離の上位
        DEC B
        JR NZ,ZX_NEW_1
        INC C               ; 256 は終わりの印
        DEC C
        RET Z
ZX_NEW_1:
        INC B
        PUSH AF             ; 読みかけの bit を控える
        LD A,(HL)           ; 新しい距離の下位7bit（bit0 は次の長さの最初の1bit）
        INC HL
        BIT 6,H
        CALL NZ,ZX_FILL
        PUSH HL
        PUSH DE
        LD H,C              ; HL = 上位 × 128
        LD L,0
        SRL B
        RR H
        RR L
        SRL A
        LD E,A
        LD A,0
        RLA
        LD C,A              ; C = 次の長さの最初の bit
        LD D,0
        OR A
        SBC HL,DE           ; 距離 = 上位 × 128 − 下位
        LD (ZX_LAST),HL
        POP DE
        POP HL
        POP AF
        RR C
        CALL ZX_GAMMA_BT
        INC BC
        CALL ZX_COPY
        ADD A,A
        JR NZ,ZX_NEW_2
        CALL ZX_NEXT
ZX_NEW_2:
        JR C,ZX_NEW
        JR ZX_LIT

; エリアスのガンマ符号を読む（ZX_GAMMAI は値のビットを反転して読む。ZX_GAMMA_BT は CY を最初の bit にする）
; 出力: BC = 値
ZX_GAMMA:
        LD BC,1
ZX_GAMMA_1:
        ADD A,A
        JR NZ,ZX_GAMMA_2
        CALL ZX_NEXT
ZX_GAMMA_2:
        RET C
        ADD A,A
        JR NZ,ZX_GAMMA_3
        CALL ZX_NEXT
ZX_GAMMA_3:
        RL C
        RL B
        JR ZX_GAMMA_1
ZX_GAMMA_BT:
        LD BC,1
        JR ZX_GAMMA_2
ZX_GAMMAI:
        LD BC,1
ZX_GAMMAI_1:
        ADD A,A
        JR NZ,ZX_GAMMAI_2
        CALL ZX_NEXT
ZX_GAMMAI_2:
        RET C
        ADD A,A
        JR NZ,ZX_GAMMAI_3
        CALL ZX_NEXT
ZX_GAMMAI_3:
        CCF
        RL C
        RL B
        JR ZX_GAMMAI_1

; 読みかけの bit を使い切ったので、次のバイトを読む（CY=1 で呼ぶ。A = 次の bit を並べたもの、CY = 最初の bit）
ZX_NEXT:
        LD A,(HL)
        INC HL
        BIT 6,H
        CALL NZ,ZX_FILL
        RLA
        RET

; すでに展開した所から BC バイト写す（距離は ZX_LAST。A は保つ）
ZX_COPY:
        PUSH HL
        LD H,D
        LD L,E
        PUSH DE
        LD DE,(ZX_LAST)
        OR A
        SBC HL,DE
        POP DE
        LDIR
        POP HL
        RET

; バッファから BC バイトそのまま写す。バッファの終わりに来たら写し足す（A は保つ）
ZX_LDIR:
        PUSH AF
ZX_LDIR_1:
        PUSH HL             ; バッファの残り（$C000 − HL）より多いか
        XOR A
        SUB L
        LD L,A
        LD A,0C0H
        SBC A,H
        LD H,A
        OR A
        SBC HL,BC
        POP HL
        JR C,ZX_LDIR_2
        LDIR
        BIT 6,H
        CALL NZ,ZX_FILL
        POP AF
        RET
ZX_LDIR_2:
        PUSH BC             ; バッファの残りだけ写し、写し足してから続ける
        XOR A
        SUB L
        LD C,A
        LD A,0C0H
        SBC A,H
        LD B,A
        EX (SP),HL
        OR A
        SBC HL,BC
        EX (SP),HL
        LDIR
        CALL ZX_FILL
        POP BC
        JR ZX_LDIR_1

; 圧縮データ（ZX_IBANK・ZX_IPTR から）をバッファいっぱいに写す
; 出力: HL = ZX_BUF（AF, BC, DE は保つ。窓は ZX_OBANK に戻す）
ZX_FILL:
        PUSH AF
        PUSH BC
        PUSH DE
        LD DE,ZX_BUF
ZX_FILL_1:
        LD A,(ZX_IBANK)
        CP 16
        JR NC,ZX_FILL_9     ; バンクRAM の終わりより後ろは読まない
        PUSH DE
        LD BC,IO_BANK
        OUT (C),A
        LD HL,0C000H        ; バッファの残り
        OR A
        SBC HL,DE
        EX DE,HL
        LD HL,8000H         ; バンクの残り
        LD BC,(ZX_IPTR)
        OR A
        SBC HL,BC
        PUSH HL
        OR A
        SBC HL,DE
        POP HL
        JR C,ZX_FILL_2
        EX DE,HL
ZX_FILL_2:
        LD B,H              ; BC = 写す長さ（少ないほう）
        LD C,L
        LD HL,(ZX_IPTR)
        POP DE
        LDIR
        BIT 7,H
        JR Z,ZX_FILL_3
        LD H,0              ; 窓の終わりを越えたら次のバンクの先頭
        LD A,(ZX_IBANK)
        INC A
        LD (ZX_IBANK),A
ZX_FILL_3:
        LD (ZX_IPTR),HL
        LD A,D
        CP 0C0H
        JR NZ,ZX_FILL_1
ZX_FILL_9:
        LD A,(ZX_OBANK)
        LD BC,IO_BANK
        OUT (C),A
        LD HL,ZX_BUF
        POP DE
        POP BC
        POP AF
        RET

ZX_IBANK:   DB 0
ZX_IPTR:    DW 0
ZX_OBANK:   DB 0
ZX_LAST:    DW 0
