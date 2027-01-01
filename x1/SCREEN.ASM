; SCREEN.ASM - 画面（テキストVRAM に直接書く。80桁×25行）
;
; テキストVRAM は入出力の $3000〜（文字）と $2000〜（属性）。左上が $3000 で、1行80文字（実機で確認）。
; 属性：下の3bit が色の番号（テキストパレットの色）、bit3 反転。
; 低い番地の部分に置く（X21PLAY.ASM の終わり。割込みからは使わない）。
; 演奏画面：0行目 題名、2行目 見出し、3〜10行目 FM と SSG、
;           12行目 PCM1 の見出し、13〜14行目 PCM1 の一覧、16行目 PCM2 の見出し、17〜18行目 PCM2 の一覧、
;           20行目 メッセージ、22行目 ファイル名と時間と演奏の状態、24行目 キーの案内（数える行は 0 から）

SCR_W       EQU 80
SCR_TEXT    EQU 3000H
SCR_ATTRB   EQU 2000H
SCR_WHITE   EQU 07H
SCR_GREY    EQU 01H         ; ミュート中の ch、使えないキーの案内
SCR_C2      EQU 02H         ; キーの案内の [TAB]
SCR_C4      EQU 04H         ; キーの案内のキー
SCR_C5      EQU 05H         ; 23行目の時間と演奏の状態
SCR_C6      EQU 06H         ; キーの案内の ESC:
SCR_REV     EQU 0FH         ; 反転（発音中・試聴中の PCM）
; 反転は色の番号を全部のビットで裏返す（地の 0 が 7、文字の色 n が 7−n）。色1（グレー）の反転は、地が色7（白）で文字が
; 色6（赤）になる
SCR_TESTMK  EQU 09H         ; PCM TEST 中の目印（白地に赤字）
SCR_MSGROW  EQU 20
SCR_FILEROW EQU 22          ; 曲の名前（1桁目）、PCM の名前（21桁目）と周波数（41桁目）、時間（59桁目）、演奏の状態（72桁目）
SCR_PRCOL   EQU 41
SCR_TMCOL   EQU 59
SCR_STCOL   EQU 72
SCR_KEYROW  EQU 24
SCR_DIAMOND EQU 0E4H        ; ◆（選んでいる PCM の印）

; ---- 文字を書く基本 ----
; 書く位置を D 行 E 桁にする（A を壊す）
SCR_AT:
        PUSH HL
        PUSH DE
        LD L,D              ; HL = 行 × 80 + 桁
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        PUSH HL
        ADD HL,HL
        ADD HL,HL
        POP DE
        ADD HL,DE
        POP DE
        PUSH DE
        LD D,0
        ADD HL,DE
        LD (SCR_CUR),HL
        POP DE
        POP HL
        RET

; A の文字を、今の位置に SCR_ATTR の色で書いて、位置を1つ進める（レジスタは保つ）
SCR_CHR:
        PUSH AF
        PUSH BC
        PUSH HL
        LD HL,(SCR_CUR)
        LD BC,SCR_TEXT
        ADD HL,BC
        LD B,H
        LD C,L
        OUT (C),A
        LD A,B
        SUB (SCR_TEXT-SCR_ATTRB)/256
        LD B,A
        LD A,(SCR_ATTR)
        OUT (C),A
        LD HL,(SCR_CUR)
        INC HL
        LD (SCR_CUR),HL
        POP HL
        POP BC
        POP AF
        RET

; DE の '$' で終わる文字列（A を壊す。DE は終わりの次）
SCR_STR:
        LD A,(DE)
        INC DE
        CP '$'
        RET Z
        CALL SCR_CHR
        JR SCR_STR

; HL から B 文字（A, B を壊す）
SCR_N:
        LD A,(HL)
        CALL SCR_CHR
        INC HL
        DJNZ SCR_N
        RET

; 空白を B 文字（A, B を壊す）
SCR_SPC:
        LD A,' '
        CALL SCR_CHR
        DJNZ SCR_SPC
        RET

; A（0〜99）を10進2桁
SCR_DEC2:
        PUSH BC
        LD B,'0'-1
SCR_DEC2_1:
        INC B
        SUB 10
        JR NC,SCR_DEC2_1
        ADD A,10+'0'
        PUSH AF
        LD A,B
        CALL SCR_CHR
        POP AF
        CALL SCR_CHR
        POP BC
        RET

; A を16進2桁
SCR_HEX8:
        PUSH AF
        RRCA
        RRCA
        RRCA
        RRCA
        CALL SCR_NIB
        POP AF
SCR_NIB:
        PUSH AF
        AND 0FH
        ADD A,90H
        DAA
        ADC A,40H
        DAA
        CALL SCR_CHR
        POP AF
        RET

; 今の位置から B 文字の色を A にする（文字は変えない。位置は進めない。BC, HL を壊す）
SCR_COLOR:
        LD HL,(SCR_CUR)
        PUSH DE
        LD DE,SCR_ATTRB
        ADD HL,DE
        POP DE
        LD C,B
SCR_COLOR_1:
        LD B,H
        PUSH BC
        LD C,L
        OUT (C),A
        POP BC
        INC HL
        DEC C
        JR NZ,SCR_COLOR_1
        RET

; D 行を空白にし、位置をその行の1桁目にする（A, B を壊す）
SCR_CLRROW:
        LD E,0
        CALL SCR_AT
        LD B,SCR_W
        CALL SCR_SPC
        LD E,1
        JP SCR_AT

; 文字の色：テキストパレットの色1〜7を、X21PLAY の色にする／LSX-Dodgers の色に戻す
; （turbo Z。$1FB0 に $80 を書いている間だけ書ける。書き方は LSX-Dodgers の起動処理と同じ）
SCR_PALON:
        LD HL,SCR_PALTBL
        JR SCR_PAL
SCR_PALOFF:
        LD HL,SCR_PALLSX
SCR_PAL:
        LD BC,IO_MULTI
        LD A,80H
        OUT (C),A
        LD C,IO_TPAL1 & 0FFH
SCR_PAL_1:
        LD A,(HL)
        OUT (C),A
        INC HL
        INC C
        LD A,C
        CP (IO_TPAL1 & 0FFH)+7
        JR NZ,SCR_PAL_1
        LD C,IO_MULTI & 0FFH
        XOR A
        OUT (C),A
        RET
; 色1〜7（GGRRBB）：グレー、緑、紫、水色、黄、赤、白
SCR_PALTBL:     DB 15H,1CH,23H,31H,3CH,0CH,3FH
SCR_PALLSX:     DB 03H,0CH,0FH,30H,33H,3CH,3FH

; 画面全体を空白にする
SCR_CLS:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD D,0
SCR_CLS_1:
        PUSH DE
        CALL SCR_CLRROW
        POP DE
        INC D
        LD A,D
        CP 25
        JR NZ,SCR_CLS_1
        RET

; ---- 演奏画面の枠（変わらない部分）----
SCR_FRAME:
        CALL SCR_RESETCH
        CALL SCR_CLS
        LD DE,0001H
        CALL SCR_AT
        LD DE,X_MSG_TITLE
        CALL SCR_STR
        LD DE,0202H
        CALL SCR_AT
        LD DE,SCR_MSG_HEAD
        CALL SCR_STR
        ; FM と SSG の名前「<1> FM 01」「<I> SSG 1」（< > の中はミュートのキー）
        LD C,0
SCR_FRAME_1:
        LD A,C              ; 行 = 3 + (ch AND 7)、桁 = ch < 8 なら 2、そうでなければ 30
        AND 07H
        ADD A,3
        LD D,A
        LD E,2
        BIT 3,C
        JR Z,SCR_FRAME_2
        LD E,30
SCR_FRAME_2:
        CALL SCR_AT
        LD A,'<'
        CALL SCR_CHR
        LD A,C              ; ch1〜8 は 1〜8、ch9〜16 は A〜H
        ADD A,'1'
        BIT 3,C
        JR Z,SCR_FRAME_4
        ADD A,'A'-'1'-8
SCR_FRAME_4:
        CALL SCR_CHR
        LD DE,SCR_MSG_FM
        CALL SCR_STR
        LD A,C
        INC A
        CALL SCR_DEC2
        INC C
        LD A,C
        CP 16
        JR NZ,SCR_FRAME_1
        LD C,0
SCR_FRAME_3:
        LD A,C
        ADD A,3
        LD D,A
        LD E,58
        CALL SCR_AT
        LD A,'<'
        CALL SCR_CHR
        LD A,C
        ADD A,'I'
        CALL SCR_CHR
        LD DE,SCR_MSG_SSG
        CALL SCR_STR
        LD A,C
        ADD A,'1'
        CALL SCR_CHR
        INC C
        LD A,C
        CP 3
        JR NZ,SCR_FRAME_3
        CALL SCR_INFO
        CALL SCR_PCMLIST
        JP SCR_UPDATE

; キーの案内とファイル名（受け取ったときなど、変わったときだけ書き直す）
SCR_INFO:
        CALL SCR_FILE
; キーの案内（25行目。24行目は空ける）。演奏画面では TAB で選んだ4つの形のどれか、PCM TEST 中は PCM TEST の案内
; 案内の文字列：1〜7 はそこからの色、$10・$11 はそこから $12 まで W・U の案内（使えないときはグレー）、0 で終わり
SCR_KEYS:
        LD A,(X_TEST)
        OR A
        JR Z,SCR_KEYS_0
        LD HL,SCR_KEYST     ; PCM TEST 中：25行目は PCM TEST の案内、24行目の頭に「 PCM TEST 」を白地に赤字で
        CALL SCR_GUIDE      ; （入っていることに気づきにくいため）
        LD A,SCR_TESTMK
        LD (SCR_ATTR),A
        LD DE,SCR_KEYROW*256-256
        CALL SCR_AT
        LD DE,SCR_MSG_TEST
        CALL SCR_STR
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        RET
SCR_KEYS_0:
        LD A,(X_GUIDE)
        ADD A,A
        LD E,A
        LD D,0
        LD HL,SCR_KEYTBL
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        EX DE,HL
; 24行目を空け、25行目に HL の案内を書く（選曲画面も使う）
SCR_GUIDE:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        PUSH HL
        LD D,SCR_KEYROW-1
        CALL SCR_CLRROW
        LD D,SCR_KEYROW
        CALL SCR_CLRROW
        LD DE,SCR_KEYROW*256
        CALL SCR_AT
        POP HL
        LD C,0              ; 0 でなければ、使えないキーの案内をグレーで書いている
SCR_KEYS_2:
        LD A,(HL)
        INC HL
        OR A
        RET Z
        CP 8
        JR NC,SCR_KEYS_3
        INC C               ; 色（グレーで書いている間は変えない）
        DEC C
        JR NZ,SCR_KEYS_2
        LD (SCR_ATTR),A
        JR SCR_KEYS_2
SCR_KEYS_3:
        CP 13H
        JR NC,SCR_KEYS_5
        CP 12H
        JR NZ,SCR_KEYS_4
        LD C,0              ; グレーの終わり
        JR SCR_KEYS_2
SCR_KEYS_4:
        PUSH HL             ; W・U の案内の始まり
        CP 10H
        JR NZ,SCR_KEYS_4U
        CALL X_CANW
        JR SCR_KEYS_4B
SCR_KEYS_4U:
        CALL X_CANU
SCR_KEYS_4B:
        POP HL
        JR NC,SCR_KEYS_2
        LD A,SCR_GREY
        LD (SCR_ATTR),A
        INC C
        JR SCR_KEYS_2
SCR_KEYS_5:
        CALL SCR_CHR
        JR SCR_KEYS_2

; 23行目「[SONG:xxxxxxxx.X21] [PCM:xxxxxxxx.P21]  15.6kHz           00:20/04:20  PLAY」。
; 曲がなければ曲の名前を空白に、PCM がなければ PCM の名前と周波数を空白にする（時間と演奏の状態は曲があるときだけ）。
; どちらもなければ何も書かない
SCR_FILE:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD D,SCR_FILEROW
        CALL SCR_CLRROW
        CALL SCR_HASPCM
        LD C,A
        LD A,(X_SONGOK)
        OR C
        RET Z
        LD DE,SCR_FILEROW*256+1
        CALL SCR_AT
        LD DE,SCR_MSG_FILE  ; 「[SONG:」
        CALL SCR_STR
        LD HL,X_FNAME
        LD A,(X_SONGOK)
        CALL SCR_NAME8
        LD DE,SCR_MSG_FILE2 ; 「.X21] [PCM:」
        CALL SCR_STR
        CALL SCR_HASPCM
        PUSH AF
        LD HL,X_PNAME
        CALL SCR_NAME8
        LD DE,SCR_MSG_FILE3 ; 「.P21]」
        CALL SCR_STR
        POP AF
        OR A
        JP Z,SCR_STATUS
        LD DE,SCR_FILEROW*256+SCR_PRCOL
        CALL SCR_AT
        CALL SV_HAS1        ; 周波数は PCM のもの（PCM1 があれば PCM1 の）
        LD A,(ENG_PCMRATE)
        JR NZ,SCR_FILE_1
        LD A,(PX2_RATE)
SCR_FILE_1:
        LD L,A              ; × 7
        ADD A,A
        ADD A,A
        ADD A,A
        SUB L
        LD E,A
        LD D,0
        LD HL,SCR_MSG_RATE
        ADD HL,DE
        LD B,7
        CALL SCR_N
        JP SCR_STATUS
; HL の名前8文字を書く（A = 0 なら空白8文字）
SCR_NAME8:
        LD B,8
        OR A
        JP NZ,SCR_N
        JP SCR_SPC
; PCM（PCM1 か PCM2）を受け取っているか（なければ A = 0）
SCR_HASPCM:
        CALL SV_HAS1
        RET NZ
        JP SV_HAS2

; PCM1 と PCM2 の見出しと一覧（それぞれ表示中のページの8個）を書く
SCR_PCMLIST:
        LD A,(X_SEL)        ; 選曲画面では書かない（HDD から PCM2 を読むときに X_P2CLR から呼ばれる。実機）
        OR A
        RET NZ
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        XOR A
        CALL SCR_PCMLIST_0
        LD A,1
SCR_PCMLIST_0:
        LD (SCR_PCH),A
        ; 表示中のページがページの数より後ろなら、最後のページにする（受け取り直してページが減ったとき）
        CALL SCR_PAGES
        LD B,A
        CALL SCR_PGPTR
        LD A,(HL)
        CP B
        JR C,SCR_PCMLIST_5
        LD A,B
        DEC A
        LD (HL),A
SCR_PCMLIST_5:
        LD A,(SCR_PCH)
        ; 見出し「<Q> PCM1 (PAGE 1/1) ◆」（◆は選んでいる方だけ）
        ADD A,A
        ADD A,A
        ADD A,12
        LD D,A
        LD E,2
        CALL SCR_AT
        LD A,'<'
        CALL SCR_CHR
        LD A,(SCR_PCH)      ; PCM1 は 9、PCM2 は 0
        OR A
        LD A,'9'
        JR Z,SCR_PCMH_1
        LD A,'0'
SCR_PCMH_1:
        CALL SCR_CHR
        LD DE,SCR_MSG_PCMHEAD
        CALL SCR_STR
        LD A,(SCR_PCH)
        ADD A,'1'
        CALL SCR_CHR
        LD DE,SCR_MSG_PAGE
        CALL SCR_STR
        CALL SCR_PGPTR
        LD A,(HL)
        ADD A,'1'
        CALL SCR_CHR
        LD A,'/'
        CALL SCR_CHR
        CALL SCR_PAGES
        ADD A,'0'
        CALL SCR_CHR
        LD A,')'
        CALL SCR_CHR
        LD A,' '
        CALL SCR_CHR
        LD A,(X_PSEL)
        LD HL,SCR_PCH
        CP (HL)
        LD A,' '
        JR NZ,SCR_PCMLIST_1
        LD A,SCR_DIAMOND
SCR_PCMLIST_1:
        CALL SCR_CHR
        ; 一覧「PCM1 00 KICK    」
        LD C,0
SCR_PCMLIST_2:
        CALL SCR_PCMAT
        LD DE,SCR_MSG_PCM
        CALL SCR_STR
        LD A,(SCR_PCH)
        ADD A,'1'
        CALL SCR_CHR
        LD A,' '
        CALL SCR_CHR
        CALL SCR_SLOT
        PUSH AF
        CALL SCR_DEC2
        LD A,' '
        CALL SCR_CHR
        POP AF
        CALL SCR_PNOTE
        INC C
        LD A,C
        CP 8
        JR NZ,SCR_PCMLIST_2
        RET

; SCR_PCH の PCM のスロット A を、受け取り済みなら鳴らすノート番号「C# 4    」、受け取っていなければ「empty   」で書く
; （8文字。X1 側の PCM の名前をなくしたため）。ノート番号 60 が C 4。12 より小さい番号は
; オクターブを 0 として書く。最大個数より後ろのスロットは、受け取り済みの印が 0 のまま（最大個数が変わると消す）なので、印だけを見る
; （BC は保つ。A, DE, HL を壊す）
SCR_PNOTE:
        PUSH BC
        LD E,A
        LD A,(SCR_PCH)
        OR A
        JR NZ,SCR_PNOTE_2
        LD L,E              ; PCM1：受け取り済みの印は PCM_VALID、ノート番号は PCM_NOTE
        LD H,PCM_VALID/256
        LD B,(HL)
        LD A,E
        ADD A,PCM_NOTE AND 0FFH
        JR SCR_PNOTE_3
SCR_PNOTE_2:
        LD A,E              ; PCM2：受け取り済みの印は PX2_TBL の +5、ノート番号は P2_NOTE
        ADD A,P2_NOTE AND 0FFH
        LD D,A
        LD A,E
        CALL PX2_ENT
        INC HL
        INC HL
        INC HL
        INC HL
        INC HL
        LD B,(HL)
        LD A,D
SCR_PNOTE_3:
        LD L,A
        LD H,PCM_NOTE/256   ; PCM_NOTE と P2_NOTE は同じページ
        LD A,B
        OR A
        JR Z,SCR_PNOTE_E
        LD A,(HL)           ; 「N:」は付けない
        SUB 12
        JR NC,SCR_PNOTE_4
        ADD A,12
SCR_PNOTE_4:
        CALL SCR_NOTE
        LD B,4
        CALL SCR_SPC
        POP BC
        RET
SCR_PNOTE_E:
        LD DE,SCR_MSG_EMPTY
        CALL SCR_STR
        POP BC
        RET

; 一覧の C 番目（0〜7）の位置へ（行 13 + SCR_PCH × 4 + C/4、桁 2 + (C AND 3) × 20）
SCR_PCMAT:
        LD A,(SCR_PCH)
        ADD A,A
        ADD A,A
        ADD A,13
        BIT 2,C
        JR Z,SCR_PCMAT_1
        INC A
SCR_PCMAT_1:
        LD D,A
        LD A,C
        AND 03H
        LD E,A
        ADD A,A
        ADD A,A
        ADD A,E             ; × 5
        ADD A,A
        ADD A,A             ; × 20
        ADD A,2
        LD E,A
        JP SCR_AT

; 一覧の C 番目のスロット番号 → A（ページ × 8 + C。HL を壊す）
SCR_SLOT:
        CALL SCR_PGPTR
        LD A,(HL)
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,C
        RET

; SCR_PCH の PCM の表示中のページの場所 → HL（X_PAGE は PCM1・PCM2 の順に並べてある）
SCR_PGPTR:
        LD HL,X_PAGE
        JP SCR_PIDX

; SCR_PCH の PCM のページの数 → A（受け取り済みのいちばん後ろのスロットまでを 8 個ずつ。1つもなければ 1。
; 前は最大個数 ÷ 8 で、最大個数 16 で 8 個までしか送っていなくても 1/2 になっていた）
SCR_PAGES:
        PUSH BC
        PUSH DE
        PUSH HL
        LD A,(SCR_PCH)
        OR A
        JR NZ,SCR_PAGES_2
        LD A,(ENG_PCMMAX)   ; PCM1：PCM_VALID の印（1バイトずつ）
        LD B,A
        LD L,A
        LD H,0
        LD DE,PCM_VALID-1
        ADD HL,DE
        LD DE,1
        JR SCR_PAGES_3
SCR_PAGES_2:
        LD A,(X_P2MAX)      ; PCM2：PX2_TBL の受け取り済み（6バイトごと）
        LD B,A
        DEC A
        CALL PX2_ENT
        LD DE,5
        ADD HL,DE
        LD DE,6
SCR_PAGES_3:
        ; 後ろのスロットから見て、受け取り済みが見つかったときの B ＝ その番号 ＋ 1
        LD A,B
        OR A
        JR Z,SCR_PAGES_5
SCR_PAGES_4:
        LD A,(HL)
        OR A                ; CY = 0
        JR NZ,SCR_PAGES_5
        SBC HL,DE
        DJNZ SCR_PAGES_4
SCR_PAGES_5:
        LD A,B
        POP HL
        POP DE
        POP BC
        ADD A,7
        RRCA
        RRCA
        RRCA
        AND 1FH
        RET NZ
        INC A
        RET

; ---- 変わる部分（メインループから呼ぶ）----
SCR_UPDATE:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        ; FM 16ch：キーオン中ならノートとパン
        LD C,0
SCR_UPDATE_1:
        LD A,C
        AND 07H
        ADD A,3
        LD D,A
        LD E,2
        BIT 3,C
        JR Z,SCR_UPDATE_2
        LD E,30
SCR_UPDATE_2:
        PUSH DE
        CALL SCR_AT
        ; ミュート中なら名前からパンまで（21文字）をグレーに
        PUSH BC
        LD HL,(ENG_MUTEFM)
        LD B,C
        INC B
SCR_UPDATE_3:
        SRL H
        RR L
        DJNZ SCR_UPDATE_3
        LD A,SCR_WHITE
        JR NC,SCR_UPDATE_4
        LD A,SCR_GREY
SCR_UPDATE_4:
        LD (SCR_ATTR),A
        LD B,21
        CALL SCR_COLOR
        POP BC
        POP DE
        LD A,E
        ADD A,12
        LD E,A
        CALL SCR_AT
        CALL SCR_FMNOTE
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        INC C
        LD A,C
        CP 16
        JR NZ,SCR_UPDATE_1
        ; SSG 3ch
        LD C,0
SCR_UPDATE_5:
        LD A,C
        ADD A,3
        LD D,A
        LD E,58
        CALL SCR_AT
        LD A,(ENG_MUTESSG)
        LD B,C
        INC B
SCR_UPDATE_6:
        RRCA
        DJNZ SCR_UPDATE_6
        LD A,SCR_WHITE
        JR NC,SCR_UPDATE_7
        LD A,SCR_GREY
SCR_UPDATE_7:
        LD (SCR_ATTR),A
        PUSH BC
        LD B,16
        CALL SCR_COLOR
        POP BC
        LD A,C
        ADD A,3
        LD D,A
        LD E,70
        CALL SCR_AT
        CALL SCR_SSGNOTE
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        INC C
        LD A,C
        CP 3
        JR NZ,SCR_UPDATE_5
        XOR A
        CALL SCR_UPPCM
        LD A,1
        CALL SCR_UPPCM
        JP SCR_STATUS

; PCM（A = 0：PCM1、1：PCM2）：ミュート中は見出しの「<Q> PCM1」と一覧をグレー（反転にしない）。
; ミュートしていなければ、発音中と試聴中の名前を反転
SCR_UPPCM:
        LD (SCR_PCH),A
        ADD A,A
        ADD A,A
        ADD A,12
        LD D,A
        LD E,2
        CALL SCR_AT
        LD HL,ENG_MUTEPCM
        CALL SCR_PIDX
        LD A,(HL)
        LD (SCR_MUTED),A
        OR A
        LD A,SCR_WHITE
        JR Z,SCR_UPPCM_1
        LD A,SCR_GREY
SCR_UPPCM_1:
        LD B,8
        CALL SCR_COLOR
        LD C,0
SCR_UPPCM_2:
        CALL SCR_PCMAT      ; 「PCM1 00 」の位置
        LD A,(SCR_MUTED)
        OR A
        LD A,SCR_GREY
        LD B,16             ; ミュート中は「PCM1 00 」と名前の16文字
        JR NZ,SCR_UPPCM_4
        LD A,SCR_WHITE
        LD B,8
        PUSH BC
        CALL SCR_COLOR
        POP BC
        LD A,E              ; 名前は「PCM1 00 」の後ろ
        ADD A,8
        LD E,A
        CALL SCR_AT
        CALL SCR_SLOT
        LD B,A
        LD HL,ENG_TSLOT
        CALL SCR_PIDX
        LD A,(HL)
        CP B
        JR Z,SCR_UPPCM_R
        LD HL,ENG_PCMNOW
        CALL SCR_PIDX
        LD A,(HL)
        CP B
        LD A,SCR_WHITE
        JR NZ,SCR_UPPCM_3
SCR_UPPCM_R:
        LD A,SCR_REV
SCR_UPPCM_3:
        LD B,8
SCR_UPPCM_4:
        PUSH BC
        CALL SCR_COLOR
        POP BC
        INC C
        LD A,C
        CP 8
        JR NZ,SCR_UPPCM_2
        RET

; FM の ch C（0〜15）のノート4文字とパン3文字を、今の位置（ノートの所）から書く（C は保つ）
; ノートはキーオン中だけ。KC と KF から、4MHz で鳴らしている分（1半音＋KF 59）を足して求める。
; パンは最初のキーオンから出し、キーオフ中も消さない。どちらも前に書いた内容と同じなら書かない（ちらつかないように）
SCR_FMNOTE:
        PUSH BC
        LD A,C
        LD (SCR_CH),A
        LD HL,ENG_KON
        CALL SCR_IDX
        LD A,(HL)
        OR A
        LD A,0FFH
        JR Z,SCR_FMNOTE_N
        LD HL,SCR_PANON
        CALL SCR_IDX
        LD (HL),1
        CALL SCR_SHBASE
        LD A,L
        ADD A,28H
        LD L,A
        LD B,(HL)           ; KC
        ADD A,08H
        LD L,A
        LD A,(HL)           ; KF（上の6bit）
        RRCA
        RRCA
        AND 3FH
        LD E,A
        LD A,B
        AND 0FH
        LD HL,SCR_KCTBL
        ADD A,L
        LD L,A
        JR NC,SCR_FMNOTE_1
        INC H
SCR_FMNOTE_1:
        LD C,(HL)           ; 音（C# = 1 〜 C = 12）
        LD A,B
        RRCA
        RRCA
        RRCA
        RRCA
        AND 07H
        LD B,A              ; オクターブ × 12
        ADD A,A
        ADD A,B
        ADD A,A
        ADD A,A
        ADD A,C
        ; HL = (オクターブ × 12 + 音) × 64 + KF + 64 + 59 + 32（四捨五入）。÷ 64 で半音の番号
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD D,0
        ADD HL,DE
        LD DE,64+59+32
        ADD HL,DE
        ADD HL,HL
        ADD HL,HL
        LD A,H
SCR_FMNOTE_N:
        CALL SCR_PUTNOTE
        LD B,2              ; ノートとパンの間の2文字は飛ばす
        CALL SCR_SKIP
        ; パン：レジスタ $20 の bit7 が R、bit6 が L（A = R × 2 + L。$FF はまだ出さない）
        LD HL,SCR_PANON
        CALL SCR_IDX
        LD A,(HL)
        OR A
        LD A,0FFH
        JR Z,SCR_FMNOTE_P
        CALL SCR_SHBASE
        LD A,L
        ADD A,20H
        LD L,A
        LD A,(HL)
        RLCA
        RLCA
        AND 03H
SCR_FMNOTE_P:
        LD HL,SCR_LPAN
        CALL SCR_IDX
        CP (HL)
        JR Z,SCR_FMNOTE_9
        LD (HL),A
        LD DE,SCR_MSG_PAN0
        INC A
        JR Z,SCR_FMNOTE_S
        DEC A
        ADD A,A
        ADD A,A             ; × 4（パンの文字列は4バイトずつ）
        LD HL,SCR_MSG_PAN0
        ADD A,L
        LD L,A
        JR NC,SCR_FMNOTE_Q
        INC H
SCR_FMNOTE_Q:
        EX DE,HL
SCR_FMNOTE_S:
        CALL SCR_STR
SCR_FMNOTE_9:
        POP BC
        RET

; SSG の ch C（0〜2）のノート4文字を書く。音量が0なら空白。前と同じなら書かない（C は保つ）
SCR_SSGNOTE:
        PUSH BC
        LD A,C
        ADD A,16
        LD (SCR_CH),A
        LD H,SH_PSG/256
        LD A,C
        ADD A,8
        LD L,A
        LD A,(HL)
        AND 1FH
        JR Z,SCR_SSGNOTE_OFF
        LD A,C              ; 周期（12bit）
        ADD A,A
        LD L,A
        LD E,(HL)
        INC L
        LD A,(HL)
        AND 0FH
        LD D,A
        OR E
        JR Z,SCR_SSGNOTE_OFF
        ; 表を先頭から見て、周期が境目より大きくなった所の音（o1 の C から）
        LD HL,SCR_TPTBL
        LD B,0
SCR_SSGNOTE_1:
        LD A,(HL)
        INC HL
        PUSH HL
        LD H,(HL)
        LD L,A
        OR A
        SBC HL,DE           ; 境目 − 周期
        POP HL
        INC HL
        JR C,SCR_SSGNOTE_2
        INC B
        LD A,B
        CP 95
        JR NZ,SCR_SSGNOTE_1
SCR_SSGNOTE_2:
        LD A,B
        ADD A,12
        JR SCR_SSGNOTE_3
SCR_SSGNOTE_OFF:
        LD A,0FFH
SCR_SSGNOTE_3:
        CALL SCR_PUTNOTE
        POP BC
        RET

; ノートの番号 A（$FF はキーオフ）を、前に書いた内容（SCR_LNOTE + SCR_CH）と違うときだけ書く。
; 書かなくても位置は4文字進める
SCR_PUTNOTE:
        LD HL,SCR_LNOTE
        CALL SCR_IDX
        CP (HL)
        LD B,4
        JR Z,SCR_SKIP
        LD (HL),A
        INC A
        JP Z,SCR_SPC
        DEC A
        JR SCR_NOTE

; 書く位置を B 文字進める
SCR_SKIP:
        PUSH HL
        LD HL,(SCR_CUR)
        LD C,B
        LD B,0
        ADD HL,BC
        LD (SCR_CUR),HL
        POP HL
        RET

; HL に SCR_PCH を足す（A は保つ）
SCR_PIDX:
        PUSH AF
        LD A,(SCR_PCH)
        JR SCR_IDX_0

; HL に SCR_CH を足す（A は保つ）
SCR_IDX:
        PUSH AF
        LD A,(SCR_CH)
SCR_IDX_0:
        ADD A,L
        LD L,A
        JR NC,SCR_IDX_1
        INC H
SCR_IDX_1:
        POP AF
        RET

; FM の ch SCR_CH の影の場所 → HL（H = OPM#1 か #2、L = ch AND 7）
SCR_SHBASE:
        LD A,(SCR_CH)
        LD H,SH_OPM1/256
        BIT 3,A
        JR Z,SCR_SHBASE_1
        INC H
SCR_SHBASE_1:
        AND 07H
        LD L,A
        RET

; ch の表示の控えを消す（曲データを受け取ったとき、画面を書き直すとき）
SCR_RESETCH:
        LD HL,SCR_PANON
        LD B,16
SCR_RESETCH_1:
        LD (HL),0
        INC HL
        DJNZ SCR_RESETCH_1
        LD HL,SCR_LNOTE     ; SCR_LNOTE と SCR_LPAN は続けて置いてある
        LD B,19+16
SCR_RESETCH_2:
        LD (HL),0FEH        ; どの値とも違うので、次は必ず書く
        INC HL
        DJNZ SCR_RESETCH_2
        RET

; A = オクターブ × 12 + 音（C = 0）を「C  4」「C# 4」の形で書く
SCR_NOTE:
        LD B,0
SCR_NOTE_1:
        CP 12
        JR C,SCR_NOTE_2
        SUB 12
        INC B
        JR SCR_NOTE_1
SCR_NOTE_2:
        ADD A,A
        LD HL,SCR_NOTENAME
        ADD A,L
        LD L,A
        JR NC,SCR_NOTE_3
        INC H
SCR_NOTE_3:
        LD A,(HL)
        CALL SCR_CHR
        INC HL
        LD A,(HL)
        CALL SCR_CHR
        LD A,' '
        CALL SCR_CHR
        LD A,B
        CP 10
        JR C,SCR_NOTE_4
        LD A,9
SCR_NOTE_4:
        ADD A,'0'
        JP SCR_CHR

; ---- 時間と演奏の状態 ----
; 23行目の右に「00:20/04:20  PLAY」（色5。前は白）。曲がなければ書かない（行は SCR_FILE が消す）
SCR_STATUS:
        LD A,(X_SEL)        ; 選曲画面では書かない（曲が終わったときなど）
        OR A
        RET NZ
        LD A,(X_SONGOK)
        OR A
        RET Z
        LD A,SCR_C5
        LD (SCR_ATTR),A
        LD DE,SCR_FILEROW*256+SCR_TMCOL
        CALL SCR_AT
        LD HL,ENG_TICKS     ; どちらも開始位置（CC110）から数える
        CALL SCR_FROMSTART
        CALL SCR_TIME
        LD A,'/'
        CALL SCR_CHR
        LD HL,ENG_TOTAL
        CALL SCR_FROMSTART
        CALL SCR_TIME
        LD DE,SCR_FILEROW*256+SCR_STCOL
        CALL SCR_AT
        LD DE,SCR_MSG_STOP
        LD A,(X_MODE)
        CP 1
        JR NZ,SCR_STATUS_4
        LD DE,SCR_MSG_PLAY
        LD A,(ENG_FDON)     ; フェードアウト中
        OR A
        LD A,1
        JR Z,SCR_STATUS_4
        LD DE,SCR_MSG_FADE
SCR_STATUS_4:
        CP 2
        JR NZ,SCR_STATUS_5
        LD DE,SCR_MSG_PAUSE
SCR_STATUS_5:
        OR A
        JR NZ,SCR_STATUS_6
        LD A,(ENG_END)
        OR A
        JR Z,SCR_STATUS_6
        LD DE,SCR_MSG_END
SCR_STATUS_6:
        JP SCR_STR

; ---- 負荷の表示（右上。開発用）----
; 「LAG  0  INT  0.4ms  LOST  0  IDLE  38%」（1行目の 41〜78桁）
;   LAG  ：処理が1ティックに収まらず、待たせたティック数の最大（1 で 5ms 未満、2 で 5ms 以上遅れた）
;   INT  ：ティック割込みが起きてから入るまでの遅れの最大
;   LOST ：割込みが止められていて、消えたティック割込みの数（消えた分だけ曲が遅れる）
;   IDLE ：割込みの処理に使われずに残っている時間（止まっているときを 100% とする）
; 「PCMLOST  0.0%」（1行目の 26〜38桁）：PCM の割込みを取りこぼした割合（ENGINE.ASM の ENG_PMEAS）
SCR_LOAD:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD DE,001AH
        CALL SCR_AT
        LD DE,SCR_MSG_PCML
        CALL SCR_STR
        CALL SCR_PMLOST
        CALL SCR_PMMAX
        LD DE,0029H
        CALL SCR_AT
        LD DE,SCR_MSG_LAG
        CALL SCR_STR
        LD A,(ENG_LAGMAX)
        CALL SCR_DEC3S
        LD DE,SCR_MSG_INT
        CALL SCR_STR
        LD A,(ENG_IMAX)     ; 64μs 単位 → 0.1ms 単位（× 16 ÷ 25、四捨五入）
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD DE,12
        ADD HL,DE
        PUSH HL
        POP IX
        LD C,0
        LD DE,25
        CALL SCR_DIV24
        PUSH IX
        POP HL
        LD A,L              ; 「16.3」の形（十の位は空白にする）
        LD B,' '
        LD C,100
        CALL SCR_DIGIT
        LD B,'0'
        LD C,10
        CALL SCR_DIGIT
        PUSH AF
        LD A,'.'
        CALL SCR_CHR
        POP AF
        ADD A,'0'
        CALL SCR_CHR
        LD DE,SCR_MSG_LOST
        CALL SCR_STR
        LD A,(ENG_ILOST)
        CALL SCR_DEC3S
        LD DE,SCR_MSG_IDLE
        CALL SCR_STR
        ; 空き = 回った回数 × 25 ÷ (最大 ÷ 4)（回った回数は2000回ほどまでなので、× 25 は16bit に収まる）
        LD HL,(X_SPINMAX)
        SRL H
        RR L
        SRL H
        RR L
        EX DE,HL
        LD A,D
        OR E
        LD A,0
        JR Z,SCR_LOAD_1     ; まだ測っていない
        LD HL,(X_SPIN)
        LD B,H
        LD C,L
        ADD HL,HL
        ADD HL,BC           ; × 3
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL           ; × 24
        ADD HL,BC           ; × 25
        PUSH HL
        POP IX
        LD C,0
        CALL SCR_DIV24
        PUSH IX
        POP HL
        LD A,H
        OR A
        LD A,100
        JR NZ,SCR_LOAD_1
        LD A,L
        CP 101
        JR C,SCR_LOAD_1
        LD A,100
SCR_LOAD_1:
        CALL SCR_DEC3S
        LD A,'%'
        JP SCR_CHR

; PCM の割込みを取りこぼした割合を「12.3%」の形で書く（まだ測っていなければ「--.-%」）。
; 来るはずの数 X = カウント × 16、来た数 Y = 進んだ数 × CTC ch0 の定数。割合 = (X − Y) ÷ X
SCR_PMLOST:
        LD HL,ENG_PMT
        LD DE,ENG_PMS
        CALL SCR_PMCALC
        JP C,SCR_PMLOST_NONE
; HL（千分率）を「12.3%」の形で書く
SCR_PMPRINT:
        PUSH HL
        POP IX
        LD C,0
        LD DE,10
        CALL SCR_DIV24      ; IX = 整数の部分、HL = 小数の1桁
        LD A,L
        PUSH AF
        PUSH IX
        POP HL
        LD A,L
        LD B,' '
        LD C,10
        CALL SCR_DIGIT
        ADD A,'0'
        CALL SCR_CHR
        LD A,'.'
        CALL SCR_CHR
        POP AF
        ADD A,'0'
        CALL SCR_CHR
        LD A,'%'
        JP SCR_CHR

; 取りこぼした割合（千分率、999 まで）→ HL。HL = カウント（3バイト）、DE = 進んだ数（3バイト）の場所。まだ測っていなければ CY = 1
; 来るはずの数 X = カウント × 16、来た数 Y = 進んだ数 × CTC ch0 の定数。割合 = (X − Y) ÷ X
SCR_PMCALC:
        PUSH DE
        LD DE,SCR_PMX
        CALL SCR_LD24
        LD B,4
SCR_PMLOST_1:
        PUSH BC
        LD HL,SCR_PMX
        CALL SCR_SHL32
        POP BC
        DJNZ SCR_PMLOST_1
        POP HL
        LD DE,SCR_PMS
        CALL SCR_LD24
        LD A,(ENG_PMRATE)
        AND 3
        LD HL,PCM_CONST
        ADD A,L
        LD L,A
        JR NC,SCR_PMLOST_2
        INC H
SCR_PMLOST_2:
        LD A,(HL)
        CALL SCR_MUL32      ; SCR_PMY = 進んだ数 × 定数
        LD HL,SCR_PMX       ; SCR_PMS = X − Y（Y の方が大きければ 0）
        LD DE,SCR_PMS
        LD BC,4
        LDIR
        LD HL,SCR_PMS
        LD DE,SCR_PMY
        CALL SCR_SUB32
        JR NC,SCR_PMLOST_3
        LD HL,SCR_PMS
        CALL SCR_CLR32
SCR_PMLOST_3:               ; X が 16384 未満になるまで、X と X − Y を同じだけ右へずらす
        LD HL,(SCR_PMX+2)
        LD A,H
        OR L
        JR NZ,SCR_PMLOST_4
        LD A,(SCR_PMX+1)
        AND 0C0H
        JR Z,SCR_PMLOST_5
SCR_PMLOST_4:
        LD HL,SCR_PMX+3
        CALL SCR_SHR32
        LD HL,SCR_PMS+3
        CALL SCR_SHR32
        JR SCR_PMLOST_3
SCR_PMLOST_5:
        LD DE,(SCR_PMX)
        LD A,D
        OR E
        SCF
        RET Z
        PUSH DE
        LD A,125            ; (X − Y) × 1000 ＝ × 125 × 8（16384 未満なので 24bit に収まる）
        CALL SCR_MUL32
        LD B,3
SCR_PMLOST_6:
        PUSH BC
        LD HL,SCR_PMY
        CALL SCR_SHL32
        POP BC
        DJNZ SCR_PMLOST_6
        LD IX,(SCR_PMY)
        LD A,(SCR_PMY+2)
        LD C,A
        POP DE
        CALL SCR_DIV24      ; IX = 千分率
        PUSH IX
        POP HL
        LD DE,1000          ; 100.0% は 99.9% にする（5文字に収めるため）
        OR A
        SBC HL,DE
        ADD HL,DE
        JR C,SCR_PMLOST_7
        LD HL,999
SCR_PMLOST_7:
        OR A
        RET

SCR_PMLOST_NONE:
        LD DE,SCR_MSG_PMNONE
        JP SCR_STR

; 「MAX(1s)  3.2%」（2行目の 26〜38桁）：約1秒ごとに区切った取りこぼしの割合の、演奏を始めてから
; いちばん大きいもの（ENGINE.ASM の ENG_PWEND）。平均の PCMLOST では、重い所の取りこぼしが薄まって見えるため。
; 選曲画面では書かない（2行目はパス）
SCR_PMMAX:
        LD A,(X_SEL)
        OR A
        RET NZ
        LD A,(ENG_PLSEQ)    ; 区切りが終わっていたら、その割合を出して、いちばん大きいものを覚える
        LD HL,SCR_PLSEQ
        CP (HL)
        JR Z,SCR_PMMAX_1
        LD (HL),A
        LD HL,ENG_PLT
        LD DE,SCR_PLT
        LD BC,6
        LDIR
        LD HL,SCR_PLT
        LD DE,SCR_PLS
        CALL SCR_PMCALC
        JR C,SCR_PMMAX_1
        LD DE,(SCR_PMMX)
        OR A
        SBC HL,DE
        ADD HL,DE
        JR C,SCR_PMMAX_1
        LD (SCR_PMMX),HL
        LD A,1
        LD (SCR_PMMOK),A
SCR_PMMAX_1:
        LD DE,011AH
        CALL SCR_AT
        LD DE,SCR_MSG_PMAX
        CALL SCR_STR
        LD A,(SCR_PMMOK)
        OR A
        JP Z,SCR_PMLOST_NONE
        LD HL,(SCR_PMMX)
        JP SCR_PMPRINT

; 4バイトの数（下の桁から）の計算。SCR_PMY = SCR_PMS × A（A, BC, DE, HL を壊す）
SCR_MUL32:
        LD C,A
        LD HL,SCR_PMY
        CALL SCR_CLR32
        LD B,8
SCR_MUL32_1:
        PUSH BC
        LD HL,SCR_PMY
        CALL SCR_SHL32
        POP BC
        SLA C
        JR NC,SCR_MUL32_2
        PUSH BC
        LD HL,SCR_PMY
        LD DE,SCR_PMS
        CALL SCR_ADD32
        POP BC
SCR_MUL32_2:
        DJNZ SCR_MUL32_1
        RET
; (HL) を0にする
SCR_CLR32:
        XOR A
        LD B,4
SCR_CLR32_1:
        LD (HL),A
        INC HL
        DJNZ SCR_CLR32_1
        RET
; (DE) = (HL) の3バイト（4バイト目は0）
SCR_LD24:
        LD BC,3
        LDIR
        XOR A
        LD (DE),A
        RET
; (HL) を左へ1つずらす
SCR_SHL32:
        LD B,4
        OR A
SCR_SHL32_1:
        RL (HL)
        INC HL
        DJNZ SCR_SHL32_1
        RET
; HL = いちばん上のバイト。右へ1つずらす
SCR_SHR32:
        LD B,4
        OR A
SCR_SHR32_1:
        RR (HL)
        DEC HL
        DJNZ SCR_SHR32_1
        RET
; (HL) += (DE)
SCR_ADD32:
        LD B,4
        OR A
SCR_ADD32_1:
        LD A,(DE)
        ADC A,(HL)
        LD (HL),A
        INC HL
        INC DE
        DJNZ SCR_ADD32_1
        RET
; (HL) −= (DE)（CY：引けなかった）
SCR_SUB32:
        LD B,4
        OR A
SCR_SUB32_1:
        LD A,(DE)
        LD C,A
        LD A,(HL)
        SBC A,C
        LD (HL),A
        INC HL
        INC DE
        DJNZ SCR_SUB32_1
        RET
SCR_PLT:        DS 3        ; 終わった区切りの分の写し（ENG_PLT・ENG_PLS）
SCR_PLS:        DS 3
SCR_PLSEQ:      DB 0
SCR_PMMX:       DW 0        ; 区切りの割合のいちばん大きいもの（千分率。演奏を始めるたびに0）
SCR_PMMOK:      DB 0        ; 1：SCR_PMMX がある
SCR_PMX:        DS 4        ; 来るはずの数
SCR_PMY:        DS 4
SCR_PMS:        DS 4

; A（0〜255）を、上の桁の0を空白にして3桁で書く
SCR_DEC3S:
        LD B,' '
        LD C,100
        CALL SCR_DIGIT
        LD C,10
        CALL SCR_DIGIT
        ADD A,'0'
        JP SCR_CHR

; A ÷ C の商（0〜9）を1桁書き、A = 余り。商が0で B が空白なら空白を書く。0でない桁を書いたら B を '0' にする（D を壊す）
SCR_DIGIT:
        LD D,'0'-1
SCR_DIGIT_1:
        INC D
        SUB C
        JR NC,SCR_DIGIT_1
        ADD A,C
        PUSH AF
        LD A,D
        CP '0'
        JR NZ,SCR_DIGIT_2
        LD A,B
        JR SCR_DIGIT_3
SCR_DIGIT_2:
        LD B,'0'
SCR_DIGIT_3:
        CALL SCR_CHR
        POP AF
        RET

; (HL) の3バイトのティック数から開始位置（X_STARTT）を引いて SCR_TTMP に置き、HL = SCR_TTMP（開始位置より前は 0）。
; MIDI の頭のセットアップの小節を、演奏時間に数えないため
SCR_FROMSTART:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD C,(HL)
        EX DE,HL            ; C:HL ＝ ティック数
        LD DE,(X_STARTT)
        OR A
        SBC HL,DE
        LD A,(X_STARTT+2)
        LD E,A
        LD A,C
        SBC A,E
        JR NC,SCR_FROMSTART_1
        XOR A
        LD H,A
        LD L,A
SCR_FROMSTART_1:
        LD (SCR_TTMP),HL
        LD (SCR_TTMP+2),A
        LD HL,SCR_TTMP
        RET

; (HL) の3バイトのティック数を「分:秒」で書く（秒 ＝ ティック × 5 ÷ 1002。1ティックは約4.992ms）
SCR_TIME:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        LD C,(HL)
        LD B,C
        PUSH DE
        EX DE,HL
        ADD HL,HL
        RL C
        ADD HL,HL
        RL C
        POP DE
        ADD HL,DE
        LD A,C
        ADC A,B
        LD C,A
        PUSH HL
        POP IX
        LD DE,1002
        CALL SCR_DIV24
        LD DE,60
        CALL SCR_DIV24
        PUSH HL
        PUSH IX
        POP HL
        LD A,L
        CALL SCR_DEC2
        LD A,':'
        CALL SCR_CHR
        POP HL
        LD A,L
        JP SCR_DEC2

; C:IX ÷ DE → C:IX（商）、HL = 余り（A, B を壊す）
SCR_DIV24:
        LD HL,0
        LD B,24
SCR_DIV24_1:
        ADD IX,IX
        RL C
        ADC HL,HL
        JR C,SCR_DIV24_3    ; 16 ビットからあふれた：必ず引ける（DE が 32768 より大きいとき）
        OR A
        SBC HL,DE
        JR NC,SCR_DIV24_2
        ADD HL,DE
        DJNZ SCR_DIV24_1
        RET
SCR_DIV24_3:
        OR A
        SBC HL,DE
SCR_DIV24_2:
        INC IX
        DJNZ SCR_DIV24_1
        RET

; ---- 表 ----
; KC の下4bit → C から数えた音（C# = 1 … C = 12。使わないコードは前の音）
SCR_KCTBL:      DB 1,2,3,3,4,5,6,6,7,8,9,9,10,11,12,12
SCR_NOTENAME:   DB 'C C#D D#E F F#G G#A A#B '
; SSG の周期の境目（o1 の C から 95 音分。2MHz ÷ 16 ÷ 周期、半音の半分の所。作り方は SCRTP.ASM の先頭）
SCR_TPTBL:
        INCLUDE "SCRTP.ASM"

; キーの案内。1〜7 は色、$10・$11 は W・U の案内の始まり、$12 はその終わり、0 で終わり。
; 矢印は X1 の文字コード：→ $1C、← $1D、↑ $1E、↓ $1F
SCR_KEYTBL:     DW SCR_KEYS1,SCR_KEYS2,SCR_KEYS3,SCR_KEYS4
SCR_KEYS1:      DB 2,'[TAB]',7,'  ',4,'SPACE:',7,'PLAY/STOP   ',4,'P:',7,'PAUSE   ',4,'O:',7,'FADE OUT   5s BACK '
                DB 4,1DH,7,' ',4,1CH,7,' FWD 10s    ',6,'ESC:',7,'EXIT',0
SCR_KEYS2:      DB 2,'[TAB]',7,'  ',4,'0-9,A-K:',7,'MUTE    ',4,'V:',7,'INVERT    ',4,'X:',7,'CLEAR    '
                DB 4,'Z:',7,'PCM CHANGE    ',4,1EH,1FH,':',7,'PCM PAGE',0
SCR_KEYS3:      DB 2,'[TAB]',7,'  ',10H,4,'W:',7,'SAVE SONG(X21 FILE)',12H,'    '
                DB 11H,4,'U:',7,'SAVE PCM(P21 FILE)',12H,'     ',4,'S:',7,'SONG SELECT',0
SCR_KEYS4:      DB 2,'[TAB]',7,'  ',4,'T:',7,'PCM TEST     ',4,'Y:',7,'BAUD',0
SCR_KEYST:      DB 4,'0-7:',7,'TEST PLAY     ',4,'Z:',7,'PCM CHANGE   ',4,1EH,1FH,':',7,'PCM PAGE               '
                DB 4,'T:',7,'END TEST  ',6,'ESC:',7,'EXIT',0
SCR_MSG_HEAD:   DB 'OPM 1       NOTE  PAN       OPM 2       NOTE  PAN       SSG         NOTE$'
SCR_MSG_FM:     DB '> FM $'
SCR_MSG_SSG:    DB '> SSG $'
SCR_MSG_PCMHEAD: DB '> PCM$'
SCR_MSG_PAGE:   DB ' (PAGE $'
SCR_MSG_PCM:    DB 'PCM$'
SCR_MSG_PAN0:   DB '   $'     ; 4バイトずつ：なし、L、R、両方
SCR_MSG_PANL:   DB 'L  $'
SCR_MSG_PANR:   DB '  R$'
SCR_MSG_PANC:   DB ' C $'
SCR_MSG_LAG:    DB 'LAG$'
SCR_MSG_INT:    DB '  INT $'
SCR_MSG_LOST:   DB 'ms  LOST$'
SCR_MSG_EMPTY:  DB 'empty   $'
SCR_MSG_PCML:   DB 'PCMLOST $'
SCR_MSG_PMNONE: DB '--.-%$'
SCR_MSG_PMAX:   DB 'MAX(1s) $'
SCR_MSG_IDLE:   DB '  IDLE $'
SCR_MSG_FILE:   DB '[SONG:$'
SCR_MSG_FILE2:  DB '.X21] [PCM:$'
SCR_MSG_FILE3:  DB '.P21]$'
SCR_MSG_RATE:   DB '15.6kHz12.5kHz10.0kHz 8.1kHz'
SCR_MSG_TEST:   DB ' PCM TEST $'
SCR_MSG_PLAY:   DB 'PLAY  $'
SCR_MSG_STOP:   DB 'STOP  $'
SCR_MSG_FADE:   DB 'FADE  $'
SCR_MSG_PAUSE:  DB 'PAUSE $'
SCR_MSG_END:    DB 'END   $'

SCR_CUR:    DW 0            ; 書く位置（$3000 からの数）
SCR_CH:     DB 0            ; 書いている ch（FM 0〜15、SSG 16〜18）
SCR_PCH:    DB 0            ; 書いている PCM（0：PCM1、1：PCM2）
SCR_PANON:  DS 16           ; 1：その ch は一度キーオンした（パンを出す）
SCR_LNOTE:  DS 19           ; 前に書いたノート（$FF：空白）
SCR_LPAN:   DS 16           ; 前に書いたパン
SCR_ATTR:   DB SCR_WHITE
SCR_TTMP:   DS 3            ; SCR_FROMSTART の答え
SCR_MUTED:  DB 0            ; 書いている PCM がミュート中なら 0 以外
