; FADE.ASM - フェードアウト
; 高い番地の部分（ティック割込みの中で動く）。キーの処理は KEY.ASM の X_K_FADE。
; 曲データを1ティック進めるたびに FD_TICK を1回呼ぶ。20ティックで1周、80周（1600ティック＝約8秒）で終わる。
; 1周の始めに下げる量を決め、FM 16ch を1ティックに1ch ずつ、続けて SSG、PCM を書き直す（1つのティックに書き込みを集めないため）。
; 曲データの書き込みは影に本来の値を残し、音源に書くときだけ下げる（ミュートと同じ所）。

FD_LEN      EQU 80          ; 周の数

FD_TICK:
        LD A,(ENG_FDON)
        DEC A
        RET NZ              ; 1：下げている間だけ
        LD HL,ENG_FDT
        LD A,(HL)
        INC (HL)
        CP 16
        JR C,FD_CH
        JR Z,FD_SSG
        CP 17
        JR Z,FD_PCM
        CP 19
        RET NZ
        ; 1周の終わり：下げる量 ＝ 周の数の2乗 ÷ 96（TL の段。1段 0.75dB。初めはゆっくり、終わりは速く。80周で約 −50dB）
        LD (HL),0
        INC HL              ; ENG_FDC
        LD A,(HL)
        ADD A,A
        INC A
        INC HL              ; ENG_FDA（端数。0〜95）
        ADD A,(HL)          ; 95 ＋ 159 まで
FD_TICK_1:
        CP 96
        JR C,FD_TICK_2
        SUB 96
        PUSH HL
        LD HL,ENG_FADE
        INC (HL)
        POP HL
        JR FD_TICK_1
FD_TICK_2:
        LD (HL),A
        DEC HL
        INC (HL)
        LD A,(HL)
        CP FD_LEN
        RET NZ
        LD A,2              ; 終わった：メインの処理（X_IDLE）が止めて、開始位置に戻す
        LD (ENG_FDON),A
        RET

; FM の ch A（0〜15）の TL を、影から書き直す
FD_CH:
        LD C,A
        AND 7
        ADD A,60H
        LD D,A
FD_CH_1:
        PUSH BC
        LD L,D
        BIT 3,C
        JR NZ,FD_CH_2
        LD H,SH_OPM1/256
        LD E,(HL)
        CALL ENG_W1
        JR FD_CH_3
FD_CH_2:
        LD H,SH_OPM2/256
        LD E,(HL)
        CALL ENG_W2
FD_CH_3:
        POP BC
        LD A,D
        ADD A,8
        LD D,A
        JP P,FD_CH_1        ; $80 になったら終わり
        RET

; SSG の音量を、影から書き直す
FD_SSG:
        LD D,8
FD_SSG_1:
        CALL ENG_FLP
        INC D
        LD A,D
        CP 11
        JR NZ,FD_SSG_1
        RET

; PCM：鳴っている音の段を、前に下げてから増えた分だけ下げる（1段 1dB）。段21 を越えた音は止める
FD_PCM:
        LD A,(ENG_FADE)     ; 段 ＝ TL の段 × 3 ÷ 4
        LD C,A
        ADD A,A
        ADD A,C
        SRL A
        SRL A
        LD HL,ENG_PFADE
        LD C,(HL)
        LD (HL),A
        SUB C
        RET Z
        LD C,A
        LD HL,PX_VOLB
        LD B,4              ; PX_FLAGS の印
        CALL FD_VADD
        CALL NC,ENG_P2STOPB
        LD HL,PX_VOL2
        LD B,2              ; PX_FLAGS の印
        CALL FD_VADD
        CALL NC,ENG_P2STOPA ; B が鳴っていれば A に移る（段は PX_VOLB）
        LD HL,PX_VOL1
        LD B,1              ; PX_FLAGS の印
        CALL FD_VADD
        CALL NC,ENG_PCMSTOP
        LD A,(PX_FLAGS)     ; 鳴っている音の、音量の表のページを書き直す
        OR A
        JP NZ,PX_PREP
        RET
; (HL) の段に C を足す（21 まで）。越えて、その音（PX_FLAGS の印 B）が鳴っていれば CY = 0
FD_VADD:
        LD A,(HL)
        ADD A,C
        LD (HL),A
        CP 22
        RET C
        LD (HL),21
        LD A,(PX_FLAGS)
        AND B
        RET NZ              ; CY = 0
        SCF
        RET

; ENG_WOPM から：ミュートしていない ch の TL（D = レジスタ、E = 値、BC = データのポート）。キャリアだけ下げて書く
; （モジュレータを下げると音色が変わるため）
FD_TL:
        LD A,(ENG_FADE)
        OR A
        JP Z,ENG_OPMOUT
        LD H,SH_OPM1/256
        BIT 3,C             ; IO_OPM2 ＝ $0709
        JR Z,FD_TL_1
        INC H
FD_TL_1:
        LD A,D              ; ALG（影の $20〜$27 の下3bit）→ キャリアの印
        AND 7
        OR 20H
        LD L,A
        LD A,(HL)
        AND 7
        LD HL,FD_CAR
        ADD A,L
        LD L,A
        JR NC,FD_TL_2
        INC H
FD_TL_2:
        LD L,(HL)
        LD A,D
        RRCA
        RRCA
        RRCA
        AND 3
        INC A
        LD H,A
        LD A,L
FD_TL_3:
        RRCA
        DEC H
        JR NZ,FD_TL_3
        JP NC,ENG_OPMOUT
        LD A,(ENG_FADE)
        ADD A,E
        LD E,A
        JP P,ENG_OPMOUT
        LD E,7FH
        JP ENG_OPMOUT
; ALG 0〜7 のキャリア（bit0：$60（M1）、bit1：$68（M2）、bit2：$70（C1）、bit3：$78（C2））
FD_CAR:     DB 08H,08H,08H,08H,0CH,0EH,0EH,0FH

; ENG_WP から：ミュートしていない SSG の音量（E = 値）。1段 約3dB なので、TL の段 ÷ 4 を引く
FD_PSG:
        LD A,(ENG_FADE)
        RRCA
        RRCA
        AND 3FH
        LD L,A
        LD A,E
        SUB L
        JR NC,FD_PSG_1
        XOR A
FD_PSG_1:
        LD E,A
        JP ENG_PSGOUT

; やめる・始める前：下げるのをやめて、量を 0 に戻す（A を壊す）
FD_CLEAR:
        XOR A
        LD (ENG_FDON),A
        LD (ENG_FADE),A
        LD (ENG_PFADE),A
        LD (ENG_FDT),A
        LD (ENG_FDC),A
        LD (ENG_FDA),A
        RET

ENG_FDON:    DB 0           ; 1：フェードアウト中、2：終わった（メインの処理が止める）
ENG_FADE:    DB 0           ; FM を下げる量（TL の段）
ENG_PFADE:   DB 0           ; PCM を下げる量（音量の段）
ENG_FDT:     DB 0           ; 周の中のティック（0〜19）。この3つは続けて置く
ENG_FDC:     DB 0           ; 済んだ周の数
ENG_FDA:     DB 0           ; 下げる量の端数
