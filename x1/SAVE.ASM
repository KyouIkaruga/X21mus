; SAVE.ASM - W（曲を .X21 で保存）と U（PCM を .P21 で保存）。低い番地の部分に置く
;
; W・U を押すと、選曲画面を保存先を選ぶ形で開く（SELECT.ASM の SEL_SAVEIN）。フォルダを選んで、もう一度 W（U）を押すと
; そのフォルダに保存する。確かめは選曲画面のまま21行目で行い、保存できたら演奏画面に戻る。同じ名前があれば「OVERWRITE MYSONG.X21? (Y/N)」、N なら
; 番号付きの候補（_01〜_99）のうちあるものを順に聞き、なくなったら「SAVE WITH NEW NAME? (Y/N)」で空いている番号にする。
; どの確かめも、Y と N のほかに ESC でも N と同じ（取りやめ）。ほかのキーは受け付けない。
; ファイルは、いったん消してから作り（$13・$16）、ランダムブロック書き込み（$26。レコードの大きさ1）で書く。

; ---- W ----
SV_W:
        CALL X_CANW
        RET C
        LD A,1
        JP SEL_SAVEIN
; 選曲画面で保存先を選んで W を押した（SELECT.ASM の SEL_SAVEGO）
SV_WGO:
        CALL SV_HERE
        LD HL,X_FNAME       ; 名前は今の曲の名前（23行目。PC から受け取った曲は #FILENAME、HDD から読んだ曲はそのファイルの名前、
                            ; W で保存したあとは保存した名前）
        LD DE,SV_NAME
        LD BC,8
        LDIR
        LD HL,SEL_EXT
        LD BC,3
        LDIR
        CALL SV_CHOOSE
        RET C
        LD DE,SV_MSG_SVSONG
        CALL X_PRSTR
        CALL X_CRLF
        ; 書く先頭部分と本体：圧縮データの写しが残っていればそのまま。圧縮していなければ展開後のデータ。
        ; 圧縮していて写しがなければ、圧縮なしの .X21 にする（先頭部分の圧縮の印を消し、本体の長さとチェックサムを直す）
        LD HL,ENG_HDR
        LD DE,SV_HDR
        LD BC,64
        LDIR
        LD HL,(ENG_HDR+18)  ; 本体：バンクRAM の先頭から、展開後の長さ
        LD (SV_BLEN),HL
        LD A,(ENG_HDR+20)
        LD (SV_BLEN+2),A
        LD HL,0
        LD (SV_BPOS),HL
        XOR A
        LD (SV_BPOS+2),A
        LD A,(ENG_HDR+5)
        AND 1
        JR Z,SV_W_1A
        LD A,(X_HASCOPY)
        OR A
        JR Z,SV_W_1
        LD HL,(X_DST)       ; 写し：X_DST から、ファイルに入っている本体の長さ
        LD (SV_BPOS),HL
        LD A,(X_DST+2)
        LD (SV_BPOS+2),A
        LD HL,(ENG_HDR+21)
        LD (SV_BLEN),HL
        LD A,(ENG_HDR+23)
        LD (SV_BLEN+2),A
        JR SV_W_1A
SV_W_1:
        LD A,(SV_HDR+5)     ; 圧縮なしにする
        AND 0FEH
        LD (SV_HDR+5),A
        LD HL,(ENG_HDR+18)
        LD (SV_HDR+21),HL
        LD A,(ENG_HDR+20)
        LD (SV_HDR+23),A
        CALL SV_PGSONG      ; 進み具合の %：チェックサムの計算と、書くの（1 ＋ 8）
        ADD HL,DE
        CALL PG_START
        CALL SV_BODYCRC
        LD (SV_HDR+30),HL
        JR SV_W_2
SV_W_1A:
        CALL SV_PGSONG
        CALL PG_START
SV_W_2:
        CALL SV_CREATE
        RET C
        LD DE,SV_HDR
        LD HL,64
        CALL SV_WRITE
        JP C,SV_FE
        CALL SV_BODYPOS
SV_W_3:
        CALL SV_NEXTN       ; BC = 次に書く長さ（0 なら終わり）
        LD A,B
        OR C
        JR Z,SV_W_4
        PUSH BC
        CALL X_BANK2BUF
        POP HL
        LD DE,ZX_BUF
        CALL SV_WRITE
        JP C,SV_FE
        CALL PG_WR
        JR SV_W_3
SV_W_4:
        CALL SV_CLOSE
        ; 23行目は保存した名前。W はそのまま使える（別の場所にも保存できるように）
        LD A,1
        LD (X_INFO),A
        LD HL,SV_NAME
        LD DE,X_FNAME
        LD BC,8
        LDIR
        JP SV_DONE

; 開発用：PC から受け取ったファイル（バンクRAM の先頭。名前は X_P2NEW の11文字、長さは X_LEN − 11）を書く。
; 書く場所と、同じ名前があるときの確かめは W と同じ
SV_FILE:
        CALL SV_BEGIN
        RET C
        LD HL,X_P2NEW
        LD DE,SV_NAME
        LD BC,11
        LDIR
        CALL SV_CHOOSE
        RET C
        LD HL,(X_LEN)
        LD DE,11
        OR A
        SBC HL,DE
        LD (SV_BLEN),HL
        XOR A
        LD (SV_BLEN+2),A
        LD H,A
        LD L,A
        LD (SV_BPOS),HL
        LD (SV_BPOS+2),A
        LD DE,SV_MSG_SVFILE ; 「SAVING FILE... LEN=004570」（書く長さ。実機で0バイトになったため出す）
        CALL X_PRSTR
        LD HL,(SV_BLEN)
        XOR A
        CALL X_PRHEX24
        CALL X_CRLF
        CALL SV_CREATE
        RET C
        CALL SV_BODYPOS
SV_FILE_1:
        CALL SV_NEXTN
        LD A,B
        OR C
        JR Z,SV_FILE_2
        PUSH BC
        CALL X_BANK2BUF
        POP HL
        LD DE,ZX_BUF
        CALL SV_WRITE
        JP C,SV_FE
        JR SV_FILE_1
SV_FILE_2:
        CALL SV_CLOSE       ; 閉じられなければ「FILE ERROR」（ファイルの長さが書かれないため）
        INC A
        JR Z,SV_FILE_3
        LD DE,SV_MSG_SAVED  ; 「SAVED LEN=004584 WROTE=004584」（書く長さと、書いた長さ。16進）
        CALL X_PRSTR
        LD DE,SV_MSG_LEN
        CALL X_PRSTR
        LD HL,(SV_BLEN)
        LD A,(SV_BLEN+2)
        CALL X_PRHEX24
        LD DE,SV_MSG_WROTE
        CALL X_PRSTR
        LD HL,(SEL_FOFS)
        LD A,(SEL_FOFS+2)
        CALL X_PRHEX24
        JP X_CRLF
SV_FILE_3:
        LD DE,SEL_MSG_FERR
        CALL X_PRSTR
        JP X_CRLF

; 本体（SV_BPOS から SV_BLEN）のチェックサム → HL
SV_BODYCRC:
        CALL SV_BODYPOS
        LD HL,0FFFFH
        LD (SV_CRC),HL
SV_BODYCRC_1:
        CALL SV_NEXTN
        LD A,B
        OR C
        JR Z,SV_BODYCRC_2
        LD HL,(SV_CRC)
        CALL X_BANK2BUF
        LD (SV_CRC),HL
        CALL PG_CK
        JR SV_BODYCRC_1
SV_BODYCRC_2:
        LD HL,(SV_CRC)
        RET

; 本体（SV_BLEN）の量（256 バイト単位）→ DE、その 8 倍 → HL
SV_PGSONG:
        LD HL,(SV_BLEN)
        LD A,(SV_BLEN+2)
        CALL PG_PAGES
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        RET

; 本体を読み始める位置（X_RBANK・X_RPTR）と残り（SV_REM）
SV_BODYPOS:
        LD HL,(SV_BPOS)
        LD A,(SV_BPOS+2)
        CALL ENG_POS
        LD (X_RBANK),A
        LD (X_RPTR),HL
        LD HL,(SV_BLEN)
        LD (SV_REM),HL
        LD A,(SV_BLEN+2)
        LD (SV_REM+2),A
        RET

; 残り（SV_REM）から、次に扱う長さ（$0E00 まで）→ BC。残りを減らす
SV_NEXTN:
        LD BC,0
        LD HL,(SV_REM)
        LD A,(SV_REM+2)
        OR A
        JR NZ,SV_NEXTN_1
        LD A,H
        OR L
        RET Z
        LD DE,0E00H
        OR A
        SBC HL,DE
        ADD HL,DE
        JR C,SV_NEXTN_2
SV_NEXTN_1:
        LD HL,0E00H
SV_NEXTN_2:
        LD B,H
        LD C,L
        LD HL,(SV_REM)
        OR A
        SBC HL,BC
        LD (SV_REM),HL
        LD A,(SV_REM+2)
        SBC A,0
        LD (SV_REM+2),A
        LD H,B              ; 進み具合の %：この分の量
        LD L,C
        XOR A
        CALL PG_PAGES
        LD (PG_N),HL
        RET

; ---- U ----
; PCM1（EMM）と PCM2（GRAM）を、1つの .P21 に保存する。名前は、PC から送った
; 「X1用のファイル名」か、HDD から読んだ .P21 の名前（後に送った・読んだほう。X_PNAME）。受け取っていない側は置かない。
; 先頭16バイトを空けて PCM1 の部分、PCM2 の部分を書き、長さが決まってから先頭16バイトを書く
SV_U:
        CALL X_CANU
        RET C
        CALL SV_HAS1        ; 周波数：両方あれば同じこと（違えば保存しない）
        JR Z,SV_U_1
        LD A,(ENG_PCMRATE)
        LD (SV_P21H+5),A
        CALL SV_HAS2
        JR Z,SV_U_2
        LD A,(PX2_RATE)
        LD HL,SV_P21H+5
        CP (HL)
        JR Z,SV_U_2
        LD DE,SV_MSG_FREQ
        CALL X_PRSTR
        JP X_CRLF
SV_U_1:
        LD A,(PX2_RATE)
        LD (SV_P21H+5),A
SV_U_2:
        LD A,2
        JP SEL_SAVEIN
; 選曲画面で保存先を選んで U を押した
SV_UGO:
        CALL SV_HERE
        LD HL,X_PNAME
        LD DE,SV_NAME
        LD BC,8
        LDIR
        LD HL,SEL_P21E
        LD BC,3
        LDIR
        CALL SV_CHOOSE
        RET C
        LD DE,SV_MSG_SVPCM
        CALL X_PRSTR
        LD DE,X_MSG_DOTS
        CALL X_PRSTR
        CALL X_CRLF
        CALL SV_PGPCM
        CALL SV_CREATE
        RET C
        LD HL,16            ; 先頭16バイトは、あとで書く
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        LD HL,SV_P21H+6
        LD B,10
SV_U_3:
        LD (HL),A
        INC HL
        DJNZ SV_U_3
        CALL SV_HAS1
        JR Z,SV_U_4
        CALL SV_P1
        RET C
        LD HL,(SEL_FOFS)    ; PCM1 の長さ ＝ 今の位置 − 16
        LD DE,16
        OR A
        SBC HL,DE
        LD (SV_P21H+6),HL
        LD A,(SEL_FOFS+2)
        SBC A,0
        LD (SV_P21H+8),A
SV_U_4:
        CALL SV_HAS2
        JR Z,SV_U_5
        LD HL,(SEL_FOFS)
        LD (SV_P2BEG),HL
        LD A,(SEL_FOFS+2)
        LD (SV_P2BEG+2),A
        CALL SV_P2
        RET C
        LD HL,(SEL_FOFS)    ; PCM2 の長さ ＝ 今の位置 − 始まり
        LD DE,(SV_P2BEG)
        OR A
        SBC HL,DE
        LD (SV_P21H+9),HL
        LD A,(SV_P2BEG+2)
        LD B,A
        LD A,(SEL_FOFS+2)
        SBC A,B
        LD (SV_P21H+11),A
SV_U_5:
        LD HL,SEL_MAGIC21   ; 先頭16バイト：「P21F」、版 1、周波数、PCM1・PCM2 の部分の長さ
        LD DE,SV_P21H
        LD BC,4
        LDIR
        LD A,1
        LD (SV_P21H+4),A
        LD HL,0
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        LD HL,16
        LD DE,SV_P21H
        CALL SV_WRITE
        JP C,SV_FE
        CALL SV_CLOSE
        JP SV_DONE

; 進み具合の % を始める：全体は、受け取ったスロットの長さの合計 × 9（チェックサムの計算 1 ＋ 書く 8）
SV_PGPCM:
        LD HL,0
        LD (PG_TOT),HL
        CALL SV_HAS1
        JR Z,SV_PGPCM_3
        XOR A
        LD (SEL_SLOT),A
SV_PGPCM_1:
        CALL SV_P1WAVE
        LD HL,(SEL_WLEN)
        LD A,(SEL_WLEN+2)
        CALL NZ,SV_PGADD
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(ENG_PCMMAX)
        CP (HL)
        JR NZ,SV_PGPCM_1
SV_PGPCM_3:
        CALL SV_HAS2
        JR Z,SV_PGPCM_5
        XOR A
        LD (SEL_SLOT),A
SV_PGPCM_4:
        CALL SV_P2WAVE
        LD HL,(SV_REM)
        LD A,0
        CALL NZ,SV_PGADD
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(X_P2MAX)
        CP (HL)
        JR NZ,SV_PGPCM_4
SV_PGPCM_5:
        LD HL,(PG_TOT)
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,DE
        JP PG_START
SV_PGADD:
        CALL PG_PAGES
        LD DE,(PG_TOT)
        ADD HL,DE
        LD (PG_TOT),HL
        RET

; PCM1 を受け取っているか（受け取ったスロットがなければ Z = 1。CY = 0）
SV_HAS1:
        LD HL,PCM_VALID
        LD B,64
        XOR A
SV_HAS1_1:
        OR (HL)
        INC HL
        DJNZ SV_HAS1_1
        OR A
        RET
; PCM2 を受け取っているか（受け取ったスロットがなければ Z = 1。CY = 0）
SV_HAS2:
        LD A,(X_P2MAX)
        OR A
        RET Z
        LD B,A
        LD C,0
SV_HAS2_1:
        LD A,C
        CALL PX2_ENT
        LD DE,5
        ADD HL,DE
        LD A,(HL)
        OR A
        RET NZ
        INC C
        DJNZ SV_HAS2_1
        XOR A
        RET

; PCM1：EMM の PCM を、.P21 の PCM1 の部分（.N1X と同じ形：周波数、最大個数、表、スロットのチェックサム、ノート番号、波形）として、
; 作ったファイルの今の位置に書く。書けなければ CY = 1（ファイルは閉じてある）
SV_P1:
        LD A,(ENG_PCMMAX)
        LD (SEL_NDXT+6),A
        LD A,(ENG_PCMRATE)
        LD (SEL_NDXT+5),A
        LD A,1              ; 種類：PCM1
        LD (SEL_NDXT+7),A
        ; 表：開始の位置（EMM の中）、長さ、チェックサム、ノート番号
        XOR A
        LD (SEL_SLOT),A
SV_P1_1:
        CALL SV_TBLPTR      ; HL = 表のこのスロットの場所
        LD A,(SEL_SLOT)
        ADD A,A
        ADD A,40H
        LD E,A
        LD D,PCM_VALID/256
        XOR A               ; 開始の位置 = 0:中位:上位
        LD (HL),A
        INC HL
        LD A,(DE)
        LD (HL),A
        INC HL
        INC E
        LD A,(DE)
        LD (HL),A
        INC HL
        PUSH HL
        LD A,(SEL_SLOT)     ; 長さ（受け取っていなければ 0）
        LD L,A
        LD H,PCM_VALID/256
        LD A,(HL)
        LD (SV_VALID),A
        CALL SEL_LENPTR
        POP DE
        LD BC,3
        LD A,(SV_VALID)
        OR A
        JR Z,SV_P1_1Z
        LDIR
        JR SV_P1_2
SV_P1_1Z:
        XOR A
        LD (DE),A
        INC DE
        LD (DE),A
        INC DE
        LD (DE),A
SV_P1_2:
        CALL SEL_CRCPTR     ; チェックサム（受け取っていなければ 0）
        LD A,(SV_VALID)
        OR A
        JR NZ,SV_P1_3
        LD HL,SV_ZERO
SV_P1_3:
        PUSH HL
        CALL SV_CRCTPTR
        EX DE,HL
        POP HL
        LDI
        LDI
        CALL SV_NOTEPTR     ; ノート番号（受け取っていなくても、覚えている値。初めは「36 ＋ スロット番号」）
        EX DE,HL
        LD A,(SEL_SLOT)
        ADD A,40H           ; PCM_NOTE の下位
        LD L,A
        LD H,PCM_NOTE/256
        LDI
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(ENG_PCMMAX)
        CP (HL)
        JP NZ,SV_P1_1
        ; 全体のチェックサム：表から後ろと、波形（受け取ったスロットを番号順に）
        CALL SV_TBLCRC
        XOR A
        LD (SEL_SLOT),A
SV_P1_4:
        CALL SV_P1WAVE      ; このスロットの EMM の位置と長さ。なければ Z
        JR Z,SV_P1_5
        LD HL,(SEL_WLEN)
        LD (SV_REM),HL
        LD A,(SEL_WLEN+2)
        LD (SV_REM+2),A
SV_P1_4A:                   ; 少しずつ計算する（EMM の位置は続きへ進む）
        CALL SV_NEXTN
        LD A,B
        OR C
        JR Z,SV_P1_5
        LD D,B
        LD E,C
        LD HL,(SV_CRC)
        XOR A
        CALL CRC_EMM
        LD (SV_CRC),HL
        CALL PG_CK
        JR SV_P1_4A
SV_P1_5:
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(ENG_PCMMAX)
        CP (HL)
        JR NZ,SV_P1_4
        CALL SV_NDXHDR
        CALL SV_WRTBL
        JP C,SV_FE
        XOR A
        LD (SEL_SLOT),A
SV_P1_6:
        CALL SV_P1WAVE
        JR Z,SV_P1_8
        LD HL,(SEL_WLEN)
        LD (SV_REM),HL
        LD A,(SEL_WLEN+2)
        LD (SV_REM+2),A
SV_P1_7:
        CALL SV_NEXTN
        LD A,B
        OR C
        JR Z,SV_P1_8
        PUSH BC
        LD HL,(SEL_EADR)    ; EMM から ZX_BUF へ（書く間にほかの処理が EMM を使ってもよいように、毎回位置を決め直す）
        LD A,(SEL_EADR+2)
        LD E,A
        CALL EMM_SETADR
        POP BC
        PUSH BC
        LD HL,ZX_BUF
SV_P1_7A:
        PUSH BC
        LD BC,IO_EMM_D
        IN A,(C)
        POP BC
        LD (HL),A
        INC HL
        DEC BC
        LD A,B
        OR C
        JR NZ,SV_P1_7A
        POP HL
        PUSH HL
        LD DE,(SEL_EADR)
        ADD HL,DE
        LD (SEL_EADR),HL
        LD A,(SEL_EADR+2)
        ADC A,0
        LD (SEL_EADR+2),A
        POP HL
        LD DE,ZX_BUF
        CALL SV_WRITE
        JP C,SV_FE
        CALL PG_WR
        JR SV_P1_7
SV_P1_8:
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(ENG_PCMMAX)
        CP (HL)
        JR NZ,SV_P1_6
        OR A
        RET

; PCM1 のスロット SEL_SLOT：受け取っていれば EMM の位置を決めて SEL_EADR に控え、長さ → SEL_WLEN、Z = 0。なければ Z = 1
SV_P1WAVE:
        LD A,(SEL_SLOT)
        LD L,A
        LD H,PCM_VALID/256
        LD A,(HL)
        OR A
        RET Z
        LD A,(SEL_SLOT)
        ADD A,A
        ADD A,40H
        LD L,A
        LD A,(HL)
        INC L
        LD E,(HL)
        LD H,A
        LD L,0
        LD (SEL_EADR),HL
        LD A,E
        LD (SEL_EADR+2),A
        CALL EMM_SETADR
        CALL SEL_LENPTR
        LD DE,SEL_WLEN
        LD BC,3
        LDIR
        OR 1
        RET

; PCM2：GRAM の PCM を、.P21 の PCM2 の部分（.N2X と同じ形：周波数、スロットの数、置き場所の表、表、
; スロットのチェックサム、波形）として、作ったファイルの今の位置に書く。書けなければ CY = 1（閉じてある）
SV_P2:
        LD A,(X_P2MAX)
        LD (SEL_NDXT+6),A
        LD A,(PX2_RATE)
        LD (SEL_NDXT+5),A
        LD A,2
        LD (SEL_NDXT+7),A
        ; 表：開始の位置（始まり × 1024）、長さ、チェックサム（受け取っていなければ 0・0）、ノート番号
        XOR A
        LD (SEL_SLOT),A
SV_P2_1:
        CALL SV_TBLPTR
        LD (HL),0
        INC HL
        PUSH HL
        LD A,(SEL_SLOT)
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2RT+2
        ADD HL,DE
        LD L,(HL)           ; 始まり × 4（中位・上位）
        LD H,0
        ADD HL,HL
        ADD HL,HL
        EX DE,HL
        POP HL
        LD (HL),E
        INC HL
        LD (HL),D
        INC HL
        PUSH HL
        CALL SV_P2LEN       ; 長さ → DE（受け取っていなければ 0）
        POP HL
        LD (HL),E
        INC HL
        LD (HL),D
        INC HL
        LD (HL),0
        LD A,D
        OR E
        LD (SV_VALID),A
        LD DE,0
        LD A,(SV_VALID)
        OR A
        JR Z,SV_P2_2
        LD A,(SEL_SLOT)
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2CRCS
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
SV_P2_2:
        PUSH DE
        CALL SV_CRCTPTR
        POP DE
        LD (HL),E
        INC HL
        LD (HL),D
        CALL SV_NOTEPTR     ; ノート番号
        EX DE,HL
        LD A,(SEL_SLOT)
        ADD A,80H           ; P2_NOTE の下位
        LD L,A
        LD H,P2_NOTE/256
        LDI
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(X_P2MAX)
        CP (HL)
        JP NZ,SV_P2_1
        ; 全体のチェックサム：置き場所の表、表、波形（受け取ったスロットを番号順に）
        CALL SV_P2PLEN
        LD B,H
        LD C,L
        LD HL,0FFFFH
        LD DE,X_P2RT+2
        CALL SV_CRCBUF
        CALL SV_TBLCRCH
        XOR A
        LD (SEL_SLOT),A
SV_P2_3:
        CALL SV_P2WAVE
        JR Z,SV_P2_4
        LD HL,(SV_REM)
        XOR A
        CALL PG_PAGES
        LD (PG_N),HL
        LD HL,(SV_CRC)
        CALL SV_GRAMCRC
        LD (SV_CRC),HL
        CALL PG_CK
SV_P2_4:
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(X_P2MAX)
        CP (HL)
        JR NZ,SV_P2_3
        CALL SV_NDXHDR
        LD HL,16            ; 先頭部分、置き場所の表、表
        LD DE,SEL_NDXT
        CALL SV_WRITE
        JR C,SV_P2_FE
        CALL SV_P2PLEN
        LD DE,X_P2RT+2
        CALL SV_WRITE
        JR C,SV_P2_FE
        CALL SV_TBLLEN
        LD DE,SEL_NDXT+16
        CALL SV_WRITE
        JR C,SV_P2_FE
        XOR A
        LD (SEL_SLOT),A
SV_P2_5:
        CALL SV_P2WAVE
        JR Z,SV_P2_7
SV_P2_6:
        CALL SV_NEXTN
        LD A,B
        OR C
        JR Z,SV_P2_7
        PUSH BC
        LD A,(SV_GBANK)
        CALL PX_SETGB
        LD HL,ZX_BUF
        LD DE,(SEL_EADR)
SV_P2_6A:
        PUSH BC
        LD B,D
        LD C,E
        IN A,(C)
        POP BC
        LD (HL),A
        INC HL
        INC DE
        DEC BC
        LD A,B
        OR C
        JR NZ,SV_P2_6A
        LD (SEL_EADR),DE
        XOR A
        CALL PX_SETGB
        POP HL
        LD DE,ZX_BUF
        CALL SV_WRITE
        JR C,SV_P2_FE
        CALL PG_WR
        JR SV_P2_6
SV_P2_7:
        LD HL,SEL_SLOT
        INC (HL)
        LD A,(X_P2MAX)
        CP (HL)
        JR NZ,SV_P2_5
        OR A
        RET
SV_P2_FE:
        XOR A
        CALL PX_SETGB
        JP SV_FE

; 置き場所の表の長さ（スロットの数 × 2）→ HL
SV_P2PLEN:
        LD A,(X_P2MAX)
        ADD A,A
        LD L,A
        LD H,0
        RET
; PCM2 のスロット SEL_SLOT の長さ → DE（受け取っていなければ 0）
SV_P2LEN:
        LD A,(SEL_SLOT)
        CALL PX2_ENT
        LD DE,5
        ADD HL,DE
        LD A,(HL)
        LD D,0
        LD E,D
        OR A
        RET Z
        LD A,(SEL_SLOT)
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2LENS
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        RET
; PCM2 のスロット SEL_SLOT：あれば GRAM の番地 → SEL_EADR、バンク → SV_GBANK、長さ → SV_REM、Z = 0。なければ Z = 1
SV_P2WAVE:
        CALL SV_P2LEN
        LD A,D
        OR E
        RET Z
        LD (SV_REM),DE
        XOR A
        LD (SV_REM+2),A
        LD A,(SEL_SLOT)
        CALL PX2_ENT
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD (SEL_EADR),DE
        LD A,(HL)
        LD (SV_GBANK),A
        OR 1
        RET
; GRAM の SEL_EADR から SV_REM バイトの CRC を HL に進める（バンクは SV_GBANK。終われば 0 に戻す）
SV_GRAMCRC:
        LD A,(SV_GBANK)
        CALL PX_SETGB
        LD DE,(SEL_EADR)
SV_GRAMCRC_1:
        PUSH DE
        LD B,D
        LD C,E
        IN A,(C)
        CALL CRC_BYTE
        POP DE
        INC DE
        PUSH HL
        LD HL,(SV_REM)
        DEC HL
        LD (SV_REM),HL
        LD A,H
        OR L
        POP HL
        JR NZ,SV_GRAMCRC_1
        XOR A
        JP PX_SETGB

; NDX の表（SEL_NDXT）のスロット SEL_SLOT の場所 → HL（SEL_NDXT + 16 + スロット × 6）
SV_TBLPTR:
        LD A,(SEL_SLOT)
        LD L,A
        LD H,0
        ADD HL,HL
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,SEL_NDXT+16
        ADD HL,DE
        RET
; チェックサムの場所 → HL（SEL_NDXT + 16 + 個数 × 6 + スロット × 2。形式の版3 で名前をなくした）
SV_CRCTPTR:
        LD A,(SEL_NDXT+6)
        LD L,A
        LD H,0
        ADD HL,HL
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE           ; × 6
        LD DE,SEL_NDXT+16
        ADD HL,DE
        LD A,(SEL_SLOT)
        ADD A,A
        LD E,A
        LD D,0
        ADD HL,DE
        RET
; ノート番号の場所 → HL（SEL_NDXT + 16 + 個数 × 8 + スロット）
SV_NOTEPTR:
        CALL SV_TBLLEN8
        LD DE,SEL_NDXT+16
        ADD HL,DE
        LD A,(SEL_SLOT)
        LD E,A
        LD D,0
        ADD HL,DE
        RET
; 表の長さ（個数 × 9：表6・チェックサム2・ノート番号1）→ HL
SV_TBLLEN:
        CALL SV_TBLLEN8
        LD A,(SEL_NDXT+6)
        LD E,A
        LD D,0
        ADD HL,DE
        RET
; 個数 × 8 → HL
SV_TBLLEN8:
        LD A,(SEL_NDXT+6)
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        RET
; 表の CRC → SV_CRC（SV_TBLCRCH は HL の CRC から続ける）
SV_TBLCRC:
        LD HL,0FFFFH
SV_TBLCRCH:
        PUSH HL
        CALL SV_TBLLEN
        LD B,H
        LD C,L
        POP HL
        LD DE,SEL_NDXT+16
        CALL SV_CRCBUF
        LD (SV_CRC),HL
        RET
; DE から BC バイトの CRC を HL に進める（BC は 1 以上）
SV_CRCBUF:
        PUSH BC
        LD A,(DE)
        INC DE
        CALL CRC_BYTE
        POP BC
        DEC BC
        LD A,B
        OR C
        JR NZ,SV_CRCBUF
        RET
; NDX の先頭16バイト（周波数、最大個数（PCM2 はスロットの数）、種類は先に入れておく）
SV_NDXHDR:
        LD HL,SEL_MAGICP
        LD DE,SEL_NDXT
        LD BC,4
        LDIR
        LD A,3              ; 形式の版3（印は X21P。SEL_MAGICP。名前は入れない）
        LD (SEL_NDXT+4),A
        XOR A
        LD HL,(SV_CRC)
        LD (SEL_NDXT+8),HL
        LD HL,SEL_NDXT+10
        LD B,6
SV_NDXHDR_1:
        LD (HL),A
        INC HL
        DJNZ SV_NDXHDR_1
        RET
; 先頭部分と表を書く
SV_WRTBL:
        CALL SV_TBLLEN
        LD DE,16
        ADD HL,DE
        LD DE,SEL_NDXT
        JP SV_WRITE

; ---- 共通 ----
; W・U：演奏を止め、選曲画面で開いているフォルダを保存先にする
SV_HERE:
        LD A,(X_MODE)
        OR A
        CALL NZ,X_STOP
        LD A,(SEL_DRV)
        LD (SEL_ODRV),A
        LD HL,(SEL_CLU)
        LD (SEL_OCLU),HL
        JP X_CRLF

; 開発用の SV_FILE：演奏を止め、保存先を決めて「SAVE TO H:\SONGS\ ? (Y/N)」と確かめる。やめたら CY = 1。
; 保存先は、選曲画面で最後に開いていたフォルダ（まだ開いていなければ、カレントドライブのルート）
SV_BEGIN:
        LD A,(X_MODE)
        OR A
        CALL NZ,X_STOP
        LD A,(SEL_INIT)     ; 選曲画面で開いたことがなければ、カレントドライブのルート
        OR A
        JR NZ,SV_BEGIN_1
        LD C,19H
        CALL SEL_BDOS
        AND 7
        LD (SV_DRV),A
        LD HL,0
        LD (SV_CLU),HL
        LD A,5CH
        LD (SV_PATH1),A
        LD HL,SV_PATH1
        LD (SV_PATHP),HL
        LD A,1
        LD (SV_PLEN),A
        JR SV_BEGIN_2
SV_BEGIN_1:
        LD A,(SEL_DRV)
        LD (SV_DRV),A
        LD HL,(SEL_CLU)
        LD (SV_CLU),HL
        LD HL,SEL_PATH
        LD (SV_PATHP),HL
        LD A,(SEL_PLEN)
        LD (SV_PLEN),A
SV_BEGIN_2:
        LD A,(SV_DRV)
        LD (SEL_ODRV),A
        LD HL,(SV_CLU)
        LD (SEL_OCLU),HL
        CALL X_CRLF
        LD DE,SV_MSG_SAVETO
        CALL X_PRSTR
        LD A,(SV_DRV)
        ADD A,'A'
        CALL X_PRCHR
        LD A,':'
        CALL X_PRCHR
        LD HL,(SV_PATHP)    ; パス（長ければ左を切って「...」）
        LD A,(SV_PLEN)
        CP SV_PATHW+1
        JR C,SV_BEGIN_3
        PUSH AF
        LD DE,X_MSG_DOTS
        CALL X_PRSTR
        POP AF
        SUB SV_PATHW-3
        LD E,A
        LD D,0
        ADD HL,DE
        LD A,SV_PATHW-3
SV_BEGIN_3:
        LD B,A
SV_BEGIN_4:
        LD A,(HL)
        CALL X_PRCHR
        INC HL
        DJNZ SV_BEGIN_4
        LD A,(SV_PLEN)      ; ルートでなければ後ろに「\」
        CP 2
        JR C,SV_BEGIN_5
        LD A,5CH
        CALL X_PRCHR
SV_BEGIN_5:
        LD DE,SV_MSG_YN
        JP SV_ASK

; DE のメッセージを出して Y／N を待つ。Y なら CY = 0、N と ESC なら CY = 1（ほかのキーは受け付けない）
SV_ASK:
        CALL X_PRSTR
SV_ASK_1:
        LD C,6
        LD E,0FFH
        CALL SEL_BDOS
        OR 20H              ; 小文字にそろえる（ESC は $3B になる）
        CP 'y'
        JR Z,SV_ASK_Y
        CP 'n'
        JR Z,SV_ASK_N
        CP 1BH+20H
        JR NZ,SV_ASK_1
SV_ASK_N:
        CALL X_MSGCLR       ; N・ESC：21行目を消す（キーが効いたことが分かるように）
        SCF
        RET
SV_ASK_Y:
        CALL X_CRLF
        OR A
        RET

; 保存する名前（SV_NAME：8文字と拡張子3文字）を決める。やめたら CY = 1
; 同じ名前があれば「OVERWRITE MYSONG.X21? (Y/N)」。N なら、番号を付けた名前（1〜5文字目＋「_01」〜「_99」）で
; すでにあるものを順に「OVERWRITE MYSON_01.X21? (Y/N)」と聞く。候補がなくなったら「SAVE WITH NEW NAME? (Y/N)」で、
; いちばん小さい空いている番号にする。空いている番号がなければ「NO FREE NAME」
SV_CHOOSE:
        CALL SV_EXISTS
        RET NC
        CALL SV_ASKOVER
        RET NC
        LD HL,SV_NAME       ; 1〜5文字目はそのまま。名前が5文字より短ければ、その後ろに「_01」
        LD B,0
SV_CHOOSE_1:
        LD A,(HL)
        CP ' '
        JR Z,SV_CHOOSE_2
        INC HL
        INC B
        LD A,B
        CP 5
        JR NZ,SV_CHOOSE_1
SV_CHOOSE_2:
        LD (HL),'_'
        INC HL
        LD (SV_NUMP),HL
        LD A,'0'
        LD (HL),A
        INC HL
        LD (HL),A
        INC HL
        LD A,5              ; 残り（8文字目まで）は空白
        SUB B
        JR Z,SV_CHOOSE_3B
        LD B,A
SV_CHOOSE_3:
        LD (HL),' '
        INC HL
        DJNZ SV_CHOOSE_3
SV_CHOOSE_3B:
        XOR A               ; いちばん小さい空いている番号（0：まだない）
        LD (SV_FREE),A
SV_CHOOSE_4:
        LD HL,(SV_NUMP)     ; 番号を1つ進める（01〜99）
        INC HL
        LD A,(HL)
        INC A
        CP '9'+1
        JR C,SV_CHOOSE_5
        LD A,'0'
        LD (HL),A
        DEC HL
        LD A,(HL)
        INC A
        CP '9'+1
        JR NC,SV_CHOOSE_8   ; 99 まで調べた
        LD (HL),A
        JR SV_CHOOSE_6
SV_CHOOSE_5:
        LD (HL),A
SV_CHOOSE_6:
        CALL SV_EXISTS
        JR NC,SV_CHOOSE_7
        CALL SV_ASKOVER     ; ある：上書きするか
        RET NC
        JR SV_CHOOSE_4
SV_CHOOSE_7:
        LD A,(SV_FREE)      ; ない：いちばん小さい空いている番号を控える
        OR A
        JR NZ,SV_CHOOSE_4
        LD HL,(SV_NUMP)
        LD A,(HL)
        LD (SV_FREE),A
        INC HL
        LD A,(HL)
        LD (SV_FREE+1),A
        JR SV_CHOOSE_4
SV_CHOOSE_8:
        LD A,(SV_FREE)
        OR A
        JR Z,SV_CHOOSE_NG
        LD DE,SV_MSG_NEW
        CALL SV_ASK
        RET C
        LD HL,(SV_NUMP)
        LD A,(SV_FREE)
        LD (HL),A
        INC HL
        LD A,(SV_FREE+1)
        LD (HL),A
        OR A
        RET
SV_CHOOSE_NG:
        LD DE,SV_MSG_NOFREE
        CALL X_PRSTR
        CALL X_CRLF
        SCF
        RET

; 「OVERWRITE MYSONG.X21? (Y/N)」と聞く。Y なら CY = 0
SV_ASKOVER:
        LD DE,SV_MSG_OVER
        CALL X_PRSTR
        LD HL,SV_NAME
        LD B,8
SV_ASKOVER_1:
        LD A,(HL)
        CP ' '
        JR Z,SV_ASKOVER_2
        CALL X_PRCHR
        INC HL
        DJNZ SV_ASKOVER_1
SV_ASKOVER_2:
        LD A,'.'
        CALL X_PRCHR
        LD HL,SV_NAME+8
        LD B,3
SV_ASKOVER_3:
        LD A,(HL)
        CALL X_PRCHR
        INC HL
        DJNZ SV_ASKOVER_3
        LD DE,SV_MSG_YN2
        JP SV_ASK

; 保存先に SV_NAME があれば CY = 1
SV_EXISTS:
        CALL SV_FCB
        LD DE,SEL_FCB
        LD C,0FH
        CALL SEL_BDOS
        INC A
        JR NZ,SV_EXISTS_1
        OR A                ; ない（CY = 0）
        RET
SV_EXISTS_1:
        CALL SEL_FCLOSE
        SCF
        RET

; 書いたファイルを閉じ、LSX-Dodgers のディスクバッファをディスクに書き出す（_FLUSH。$5F）。閉じた結果（A）を返す
; LSX-Dodgers は書いた内容をバッファに残すので、閉じただけでは IPL リセットでファイルが0バイトに戻ることがある
; （実機で種類5のファイルが SAVED のあと0バイトになった）
SV_CLOSE:
        CALL SEL_FCLOSE
        PUSH AF
        LD B,0FFH           ; すべてのドライブ
        LD D,0
        LD C,5FH
        CALL SEL_BDOS
        POP AF
        RET

; SEL_FCB に保存先と SV_NAME を入れる
SV_FCB:
        LD HL,SV_NAME
        CALL SEL_FCBNEW
        LD BC,11
        LDIR
        RET

; SV_NAME を（あれば消してから）作り、書く位置を先頭にする。作れなければ「FILE ERROR」で CY = 1
SV_CREATE:
        LD HL,SV_NAME       ; 一覧を読んだあとでも消えるように、開いてから消す（SEL_FDEL）
        CALL SEL_FDEL
        CALL SV_FCB
        LD DE,SEL_FCB
        LD C,16H
        CALL SEL_BDOS
        INC A
        JR Z,SV_CREATE_NG
        LD HL,1             ; レコードの大きさは1バイト
        LD (SEL_FCB+14),HL
        LD HL,0
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        RET
SV_CREATE_NG:
        LD DE,SEL_MSG_FERR
        CALL X_PRSTR
        CALL X_CRLF
        SCF
        RET

; DE から HL バイトを、作ったファイルの今の位置（SEL_FOFS）に書き、位置を進める。書けなければ CY = 1
SV_WRITE:
        PUSH HL
        LD C,1AH
        CALL SEL_BDOS
        LD HL,(SEL_FOFS)
        LD (SEL_FCB+33),HL
        LD A,(SEL_FOFS+2)
        LD L,A
        LD H,0
        LD (SEL_FCB+35),HL
        POP HL
        PUSH HL
        LD DE,SEL_FCB
        LD C,26H
        CALL SEL_BDOS
        POP DE
        OR A
        SCF
        RET NZ
        LD HL,(SEL_FOFS)
        ADD HL,DE
        LD (SEL_FOFS),HL
        LD A,(SEL_FOFS+2)
        ADC A,0
        LD (SEL_FOFS+2),A
        OR A
        RET

; 書いている途中で書けなかった：閉じて「FILE ERROR」
SV_FE:
        CALL SV_CLOSE
        LD DE,SEL_MSG_FERR
        CALL X_PRSTR
        CALL X_CRLF
        SCF
        RET

; 済んだ：「SAVED」
SV_DONE:
        LD A,(X_SEL)        ; W・U は保存先を選ぶ選曲画面から来るので、演奏画面に戻ってから「SAVED」
        OR A
        CALL NZ,SEL_EXIT
        LD DE,SV_MSG_SAVED
        CALL X_PRSTR
        JP X_CRLF

SV_PATHW    EQU 56          ; 21行目にパスを出せる幅（これより長ければ左を切って「...」）

SV_MSG_SAVETO:  DB 'SAVE TO $'
SV_MSG_YN:      DB ' ? (Y/N)$'
SV_MSG_OVER:    DB 'OVERWRITE $'
SV_MSG_YN2:     DB '? (Y/N)$'
SV_MSG_NEW:     DB 'SAVE WITH NEW NAME? (Y/N)$'
SV_MSG_NOFREE:  DB 'NO FREE NAME$'
SV_MSG_SVSONG:  DB 'SAVING SONG...$'
SV_MSG_SVFILE:  DB 'SAVING FILE... LEN=$'
SV_MSG_LEN:     DB ' LEN=$'
SV_MSG_WROTE:   DB ' WROTE=$'
SV_MSG_SVPCM:   DB 'SAVING PCM$'
SV_MSG_FREQ:    DB 'PCM1 AND PCM2 FREQ DIFFER$'
SV_MSG_SAVED:   DB 'SAVED$'
SV_ZERO:        DW 0

SV_P21H:    DS 16           ; 書く .P21 の先頭16バイト
SV_P2BEG:   DS 3            ; PCM2 の部分の始まり
SV_VALID:   DB 0
SV_NAME:    DS 11           ; 保存する名前（8文字と拡張子3文字）
SV_NUMP:    DW 0            ; 名前の中の番号の場所
SV_FREE:    DS 2            ; いちばん小さい空いている番号（2文字。0：ない）
SV_DRV:     DB 0            ; 保存先のドライブとフォルダ
SV_CLU:     DW 0
SV_PATHP:   DW 0            ; 保存先のパス（21行目に出す）
SV_PLEN:    DB 0
SV_PATH1:   DB 0
SV_HDR:     DS 64           ; 書く .X21 の先頭部分
SV_BPOS:    DS 3            ; 書く本体のバンクRAM の中の位置と長さ
SV_BLEN:    DS 3
SV_REM:     DS 3
SV_CRC:     DW 0
SV_GBANK:   DB 0
