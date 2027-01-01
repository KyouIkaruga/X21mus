; PROG.ASM - 保存と読み込みの進み具合を % で出す
; 低い番地の部分。割込みの外でだけ使う。どれもレジスタとフラグを保つ。
; 量は 256 バイト単位で数える。保存では、書く前のチェックサムの計算を 1、HDD に書くのを 8 の重みにする
; （書くほうがずっと長いので、同じ重みだと数字の進む速さが大きく変わるため）

; HL = 全体の量。今のメッセージのすぐ後ろに「   0%」を出す
PG_START:
        LD (PG_TOT),HL
        PUSH HL
        LD HL,(X_MCUR)
        LD (PG_CUR),HL
        LD HL,0
        LD (PG_DONE),HL
        POP HL
        PUSH AF
        LD A,0FFH
        LD (PG_LAST),A
        POP AF
        JR PG_SHOW

; 読み込みの始まり：全体は、開いたファイル（SEL_FCB）の長さ
PG_LDSTART:
        PUSH AF
        PUSH HL
        LD HL,(SEL_FCB+16)
        LD A,(SEL_FCB+18)
        CALL PG_PAGES
        CALL PG_START
        POP HL
        POP AF
        RET

; 読み込み：ファイルの今の位置（SEL_FOFS）まで済んだ
PG_LD:
        PUSH AF
        PUSH HL
        LD HL,(SEL_FOFS)
        LD A,(SEL_FOFS+2)
        CALL PG_PAGES
        LD (PG_DONE),HL
        POP HL
        POP AF
        JR PG_SHOW

; 保存：PG_N の分を書いた
PG_WR:
        PUSH AF
        PUSH HL
        LD HL,(PG_N)
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        JR PG_ADD
; 保存：PG_N の分のチェックサムを計算した
PG_CK:
        PUSH AF
        PUSH HL
        LD HL,(PG_N)
PG_ADD:
        PUSH DE
        LD DE,(PG_DONE)
        ADD HL,DE
        LD (PG_DONE),HL
        POP DE
        POP HL
        POP AF
; PG_DONE ÷ PG_TOT を % で書く（数字が変わったときだけ）
PG_SHOW:
        PUSH AF
        PUSH BC
        PUSH DE
        PUSH HL
        PUSH IX
        LD DE,(PG_DONE)
        LD A,100
        CALL PCM_MUL16      ; C:HL = 済んだ量 × 100
        PUSH HL
        POP IX
        LD DE,(PG_TOT)
        LD A,D
        OR E
        JR Z,PG_SHOW_9
        CALL SCR_DIV24
        PUSH IX
        POP HL
        LD A,H
        OR A
        LD A,100
        JR NZ,PG_SHOW_1
        LD A,L
        CP 100
        JR C,PG_SHOW_1
        LD A,100
PG_SHOW_1:
        LD HL,PG_LAST
        CP (HL)
        JR Z,PG_SHOW_9
        LD (HL),A
        LD C,A
        LD HL,(SCR_CUR)     ; 画面の他の部分の書く位置と色は保つ
        PUSH HL
        LD A,(SCR_ATTR)
        PUSH AF
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD HL,(PG_CUR)
        LD (SCR_CUR),HL
        PUSH BC
        LD A,' '
        CALL SCR_CHR
        POP BC
        LD A,C
        CALL SCR_DEC3S
        LD A,'%'
        CALL SCR_CHR
        POP AF
        LD (SCR_ATTR),A
        POP HL
        LD (SCR_CUR),HL
PG_SHOW_9:
        POP IX
        POP HL
        POP DE
        POP BC
        POP AF
        RET

; A:HL バイト → HL = 256 バイト単位（切り上げ。A を壊す）
PG_PAGES:
        PUSH DE
        LD DE,0FFH
        ADD HL,DE
        ADC A,0
        LD L,H
        LD H,A
        POP DE
        RET

PG_TOT:     DW 0            ; 全体の量
PG_DONE:    DW 0            ; 済んだ量
PG_N:       DW 0            ; 保存で、今扱っている分（256 バイト単位）
PG_CUR:     DW 0            ; 書く位置
PG_LAST:    DB 0            ; 今出ている数字
