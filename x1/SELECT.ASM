; SELECT.ASM - 選曲画面。低い番地の部分に置く
;
; 演奏画面の S で入り、ESC で演奏画面に戻る。入っている間も演奏は続ける（ディスクを読む間は、LSX-Dodgers が
; 割込みを止めるので、音が少し途切れることがある）。
; フォルダは LSX-Dodgers のカレントディレクトリを変えずに、FCB の +14（探すフォルダのクラスタ番号 ＋ 1。1 でルート）で選ぶ。
; そのため、開いているフォルダのパスはこちらで覚える。
; 画面（数える行は 0 から）：0行目 題名、2行目 ドライブとパス、4〜18行目 一覧（左にフォルダ1列、右に曲4列）、
;       20行目 メッセージ、24行目 キーの案内
; ドライブは A〜H のうち、RAM ディスク（EMM・バンクRAM・GRAM。この本体が PCM と曲データに使う）でないもの

SEL_TOP     EQU 4           ; 一覧の最初の行
SEL_ROWS    EQU 15          ; 一覧の行数（フォルダの1ページ）
SEL_FPAGE   EQU 60          ; 曲の1ページ（4列 × 15行）
SEL_FX      EQU 20          ; 曲の1列目の「>」の桁（列ごとに15桁）
SEL_MAX     EQU 255         ; フォルダと曲は、それぞれここまで覚える
SEL_PATHMAX EQU 96          ; パスの長さの上限
SEL_PATHW   EQU 68          ; 2行目にパスを出せる幅（これより長ければ左を切って「...」）

; ---- S：選曲画面に入る ----
SEL_ENTER:
        XOR A
; W・U（SAVE.ASM）：A = 1（.X21）・2（.P21）で、保存先を選ぶ形で入る。
; 一覧の右の列には保存する種類のファイルだけを出し、RETURN はフォルダだけ開く。DEL は効かない。
; もう一度 W（U）を押すと、開いているフォルダに保存する（保存できたら演奏画面に戻る）。ESC は保存せずに戻る
SEL_SAVEIN:
        LD (SEL_SAVE),A
        LD A,1              ; 読み込み・保存は展開用のバッファを使うので、次に鳴らす前に音量の段の表を作り直す
        LD (PCM_TDIRTY),A
        LD A,1
        LD (X_SEL),A
        LD A,(SEL_INIT)     ; 初めてなら、カレントドライブのルートから
        OR A
        JR NZ,SEL_ENTER_1
        INC A
        LD (SEL_INIT),A
        LD C,19H            ; カレントドライブ（A：0 〜 H：7）
        CALL SEL_BDOS
        AND 7
        LD (SEL_CUR),A
        DEC A               ; SEL_NEXTDRV が、その次（＝カレントドライブ）から探す
        LD (SEL_DRV),A
        JP SEL_NEXTDRV
SEL_ENTER_1:
        CALL SEL_READ
        JP SEL_DRAWALL

; ---- LSX-Dodgers のシステムコール（選曲画面と保存から呼ぶもの）----
; 呼んだあとで割込みを許す。LSX-Dodgers は、ファイルを書くときに日付と時刻を本体の時計から読み（X1IO.ASM の
; _SYS2A・_SYS2C）、その処理（COMOUT）が割込みを止めたまま戻ってくるため（実機で W のあとキーが効かなくなった）
SEL_BDOS:
        CALL BDOS
        EI
        RET

; ---- ESC：演奏画面に戻る ----
SEL_EXIT:
        XOR A
        LD (X_SEL),A
        LD (SEL_SAVE),A
        CALL X_CRLF
        JP SCR_FRAME

; ---- キー（A = 大文字にしたキー）----
SEL_KEY:
        LD B,A
        LD A,(SEL_SAVE)     ; 保存先を選ぶ間：W（U）で保存、DEL は効かない
        OR A
        JR Z,SEL_KEY_0
        LD C,'W'
        DEC A
        JR Z,SEL_KEY_S
        LD C,'U'
SEL_KEY_S:
        LD A,B
        CP C
        JP Z,SEL_SAVEGO
        CP 08H
        RET Z
SEL_KEY_0:
        LD A,B
        CP 1BH
        JR Z,SEL_EXIT
        CP 0DH
        JP Z,SEL_OPEN
        CP 'D'
        JP Z,SEL_NEXTDRV
        CP 08H              ; DEL（INS/DEL キー）
        JP Z,SEL_DEL
        LD B,A
        LD A,(SEL_AREA)
        OR A
        LD A,B
        JR NZ,SEL_KEYF
        ; フォルダの列
        CP 1EH              ; ↑
        JR NZ,SEL_KEYD_1
        LD A,(SEL_DI)
        OR A
        RET Z
        DEC A
        JR SEL_MOVED
SEL_KEYD_1:
        CP 1FH              ; ↓
        JR NZ,SEL_KEYD_2
        LD A,(SEL_ND)
        LD B,A
        LD A,(SEL_DI)
        INC A
        CP B
        RET NC
        JR SEL_MOVED
SEL_KEYD_2:
        CP 1CH              ; →：曲の列へ
        RET NZ
        LD A,(SEL_NF)
        OR A
        RET Z
        CALL SEL_MARKOFF
        LD A,1
        LD (SEL_AREA),A
        JP SEL_MARKON
; 曲の列
SEL_KEYF:
        LD C,A
        LD A,(SEL_NF)
        LD B,A
        LD A,(SEL_FI)
        LD E,A
        LD A,C
        CP 1EH              ; ↑：1行上
        JR NZ,SEL_KEYF_1
        LD A,E
        SUB 4
        RET C
        JR SEL_MOVEF
SEL_KEYF_1:
        CP 1FH              ; ↓：1行下
        JR NZ,SEL_KEYF_2
        LD A,E
        ADD A,4
        JR C,SEL_KEYF_N
        CP B
        RET NC
        JR SEL_MOVEF
SEL_KEYF_2:
        CP 1CH              ; →
        JR NZ,SEL_KEYF_3
        LD A,E
        INC A
        CP B
        RET NC
        JR SEL_MOVEF
SEL_KEYF_3:
        CP 1DH              ; ←：左端ならフォルダの列へ
        RET NZ
        LD A,E
        AND 3
        JR Z,SEL_KEYF_4
        LD A,E
        DEC A
        JR SEL_MOVEF
SEL_KEYF_4:
        LD A,(SEL_ND)
        OR A
        RET Z
        CALL SEL_MARKOFF
        XOR A
        LD (SEL_AREA),A
        JP SEL_MARKON
SEL_KEYF_N:
        RET

; カーソルを動かす（A = 新しい位置）。ページが変われば一覧を書き直す
SEL_MOVED:
        PUSH AF
        CALL SEL_MARKOFF
        POP AF
        LD (SEL_DI),A
        JR SEL_MOVED_1
SEL_MOVEF:
        PUSH AF
        CALL SEL_MARKOFF
        POP AF
        LD (SEL_FI),A
SEL_MOVED_1:
        CALL SEL_PAGES
        LD HL,(SEL_PGS)
        OR A
        SBC HL,DE
        JP NZ,SEL_DRAWLIST
        JP SEL_MARKON

; 保存先を選んで W（U）を押した：選曲画面のまま、21行目で上書きと名前を確かめて保存する。
; 保存できたら演奏画面に戻る（SAVE.ASM の SV_DONE）。確かめを N・ESC でやめたら、保存先を選ぶ画面のまま
SEL_SAVEGO:
        LD A,(SEL_SAVE)
        DEC A
        JP Z,SV_WGO
        JP SV_UGO

; ---- RETURN：フォルダに入る、曲（.X21）を読む、PCM（.P21）を読む ----
SEL_OPEN:
        LD A,(SEL_AREA)
        OR A
        JR Z,SEL_OPEN_D
        LD A,(SEL_SAVE)     ; 保存先を選ぶ間は、ファイルを開かない
        OR A
        RET NZ
        LD A,(SEL_NF)
        OR A
        RET Z
        LD A,(SEL_FI)
        CALL SEL_FPTR
        PUSH HL
        LD A,(SEL_FI)
        CALL SEL_TPTR
        LD A,(HL)
        POP HL
        OR A                ; .P21 なら PCM を読む
        JP NZ,SEL_OPENP21
        JP SEL_LOAD
SEL_OPEN_D:
        LD A,(SEL_ND)
        OR A
        RET Z
        LD A,(SEL_DI)
        CALL SEL_DPTR
        PUSH HL
        LD A,(HL)           ; 「..」なら1つ上へ
        CP '.'
        JR NZ,SEL_OPEN_1
        CALL SEL_POP
        JR SEL_OPEN_2
SEL_OPEN_1:
        CALL SEL_PUSH
        JR NC,SEL_OPEN_2
        POP HL
        LD DE,SEL_MSG_LONG
        CALL X_PRSTR
        JP X_CRLF
SEL_OPEN_2:
        POP HL
        LD DE,11            ; クラスタ番号（「..」でルートなら 0）
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD (SEL_CLU),DE
        CALL SEL_READ
        CALL SEL_DRAWPATH
        JP SEL_DRAWLIST

; パスの後ろにフォルダの名前（HL = 名前8文字と拡張子3文字）を足す。長すぎれば CY = 1 で何もしない（HL は保つ）
SEL_PUSH:
        PUSH HL
        LD DE,SEL_NAME      ; 名前を「NAME.EXT」の形にする → B = 長さ
        CALL SEL_FMT
        POP HL
        LD A,(SEL_PLEN)
        CP 2                ; ルート（「\」だけ）でなければ区切りを足す
        JR C,SEL_PUSH_1
        INC A
SEL_PUSH_1:
        ADD A,B
        CP SEL_PATHMAX+1
        CCF
        RET C
        PUSH HL
        LD C,A              ; 新しい長さ
        LD A,(SEL_PLEN)
        LD E,A
        LD D,0
        LD HL,SEL_PATH
        ADD HL,DE
        CP 2
        JR C,SEL_PUSH_2
        LD (HL),5CH         ; \
        INC HL
SEL_PUSH_2:
        EX DE,HL
        LD HL,SEL_NAME
        LD A,C
        LD C,B
        LD B,0
        LDIR
        LD (SEL_PLEN),A
        POP HL
        OR A
        RET

; パスの最後のフォルダを外す（最後の「\」の手前まで。ルートなら「\」だけ残す）
SEL_POP:
        LD A,(SEL_PLEN)
        LD E,A
        LD D,0
        LD HL,SEL_PATH
        ADD HL,DE
SEL_POP_1:
        DEC HL
        DEC E
        JR Z,SEL_POP_2
        LD A,(HL)
        CP 5CH
        JR NZ,SEL_POP_1
        LD A,E
        LD (SEL_PLEN),A
        RET
SEL_POP_2:
        LD A,1
        LD (SEL_PLEN),A
        RET

; HL の名前8文字と拡張子3文字を、DE に「NAME.EXT」の形で書く（空白は除く）→ B = 長さ
SEL_FMT:
        LD B,0
        LD C,8
SEL_FMT_1:
        LD A,(HL)
        INC HL
        CP ' '
        JR Z,SEL_FMT_2
        LD (DE),A
        INC DE
        INC B
SEL_FMT_2:
        DEC C
        JR NZ,SEL_FMT_1
        LD A,(HL)
        CP ' '
        RET Z
        LD A,'.'
        LD (DE),A
        INC DE
        INC B
        LD C,3
SEL_FMT_3:
        LD A,(HL)
        INC HL
        CP ' '
        RET Z
        LD (DE),A
        INC DE
        INC B
        DEC C
        JR NZ,SEL_FMT_3
        RET

; ---- D：次のドライブ（LSX-Dodgers にあり、RAM ディスクでないもの）のルートへ ----
; RAM ディスク（装置の名前が EMM0・BRAM・GRAM）は、この本体が PCM1・曲データ・PCM2 に使うので飛ばす。
; ドライブ名では決めない（LSX-Dodgers の hdd コマンドで、HDD を A〜H のどれにでもマウントできるため）
SEL_NEXTDRV:
        LD A,(SEL_DRV)
        LD B,8
SEL_NEXTDRV_1:
        INC A
        AND 7
        LD (SEL_TRY),A
        PUSH BC
        PUSH IX
        LD E,A
        LD C,1FH            ; ディスク装置のパラメータ：ないドライブならキャリーが立つ（LSX-Dodgers の GETDPB）。IX = そのドライブの DPB
        CALL SEL_BDOS           ; A（FAT のセクタ数）は、FAT16 の HDD や 1.29 以前では 0 なので使わない
        CCF
        CALL C,SEL_USABLE   ; CY = 1：使える
        POP IX
        POP BC
        LD A,(SEL_TRY)
        JR C,SEL_NEXTDRV_4
        DJNZ SEL_NEXTDRV_1
        LD A,(SEL_CUR)      ; どれもなければ、カレントドライブを開く
SEL_NEXTDRV_4:
        LD (SEL_DRV),A
        LD HL,0
        LD (SEL_CLU),HL
        LD A,5CH            ; パスは「\」
        LD (SEL_PATH),A
        LD A,1
        LD (SEL_PLEN),A
        CALL SEL_READ
        JP SEL_DRAWALL

; IX の DPB の装置の名前（+1CH の4文字）が RAM ディスクなら CY = 0、ほかは CY = 1
SEL_USABLE:
        PUSH IX
        POP HL
        LD DE,1CH
        ADD HL,DE
        LD DE,SEL_RAMNM
        LD C,3
SEL_USABLE_1:
        PUSH HL
        LD B,4
SEL_USABLE_2:
        LD A,(DE)
        CP (HL)
        JR NZ,SEL_USABLE_3
        INC HL
        INC DE
        DJNZ SEL_USABLE_2
        POP HL
        OR A                ; 全部同じ：RAM ディスク
        RET
SEL_USABLE_3:
        INC DE              ; その名前の残りを飛ばす
        DJNZ SEL_USABLE_3
        POP HL
        DEC C
        JR NZ,SEL_USABLE_1
        SCF
        RET

SEL_RAMNM:  DB 'EMM0','BRAM','GRAM'

; ---- 開いているフォルダを読む：フォルダ（「.」を除く）と .X21・.P21 を、ディレクトリの並びのまま覚える ----
SEL_READ:
        XOR A
        LD (SEL_ND),A
        LD (SEL_NF),A
        LD (SEL_DI),A
        LD (SEL_FI),A
        LD DE,SEL_DTA
        LD C,1AH
        CALL SEL_BDOS
        LD HL,SEL_FCB
        LD B,40
SEL_READ_0:
        LD (HL),0
        INC HL
        DJNZ SEL_READ_0
        LD A,(SEL_DRV)
        INC A
        LD (SEL_FCB),A
        LD HL,SEL_FCB+1
        LD B,11
SEL_READ_1:
        LD (HL),'?'
        INC HL
        DJNZ SEL_READ_1
        LD A,10H            ; フォルダも探す（不可視・システム・ボリューム名は出ない）
        LD (SEL_FCB+13),A
        LD HL,(SEL_CLU)
        INC HL
        LD (SEL_FCB+14),HL
        LD DE,SEL_FCB
        LD C,11H
        CALL SEL_BDOS
SEL_READ_2:
        OR A
        JR NZ,SEL_READ_9
        CALL SEL_ENT
        LD C,12H
        CALL SEL_BDOS
        JR SEL_READ_2
SEL_READ_9:
        LD A,(SEL_NF)       ; 曲があれば曲の先頭、なければフォルダの先頭から
        OR A
        JR Z,SEL_READ_A
        LD A,1
SEL_READ_A:
        LD (SEL_AREA),A
        RET

; 見つかった1つ（SEL_DTA：ドライブ番号、続けてディレクトリエントリ32バイト）を覚える
SEL_ENT:
        LD HL,SEL_DTA+1
        LD A,(HL)           ; 「.」（自分）は出さない
        CP '.'
        JR NZ,SEL_ENT_1
        INC HL
        LD A,(HL)
        CP ' '
        RET Z
SEL_ENT_1:
        LD A,(SEL_DTA+1+0BH)
        AND 10H
        JR Z,SEL_ENT_F
        LD A,(SEL_ND)       ; フォルダ：名前と拡張子11文字、クラスタ番号2バイト
        CP SEL_MAX
        RET NC
        CALL SEL_DPTR
        EX DE,HL
        LD HL,SEL_DTA+1
        LD BC,11
        LDIR
        LD HL,(SEL_DTA+1+1AH)
        EX DE,HL
        LD (HL),E
        INC HL
        LD (HL),D
        LD A,(SEL_ND)       ; 更新した時刻と年月日（4バイト。23行目に出す）
        CALL SEL_DIPTR
        EX DE,HL
        LD HL,SEL_DTA+1+16H
        LD BC,4
        LDIR
        LD HL,SEL_ND
        INC (HL)
        RET
SEL_ENT_F:
        ; 拡張子から種類を決める（C = 0：X21、1：P21。SEL_EXTS の並び）
        LD DE,SEL_EXTS
        LD C,0
SEL_ENT_F0:
        PUSH DE
        LD HL,SEL_DTA+1+8
        LD B,3
SEL_ENT_F1:
        LD A,(DE)
        CP (HL)
        JR NZ,SEL_ENT_F2
        INC HL
        INC DE
        DJNZ SEL_ENT_F1
        POP DE
        JR SEL_ENT_F3
SEL_ENT_F2:
        POP DE
        INC DE
        INC DE
        INC DE
        INC C
        LD A,C
        CP 2
        JR NZ,SEL_ENT_F0
        RET
SEL_ENT_F3:
        LD A,(SEL_SAVE)     ; 保存先を選ぶ間は、保存する種類だけ
        OR A
        JR Z,SEL_ENT_F4
        DEC A
        CP C
        RET NZ
SEL_ENT_F4:
        LD A,(SEL_NF)
        CP SEL_MAX
        RET NC
        PUSH BC
        CALL SEL_FPTR
        EX DE,HL
        LD HL,SEL_DTA+1
        LD BC,8
        LDIR
        POP BC
        LD A,(SEL_NF)
        CALL SEL_TPTR
        LD (HL),C
        LD A,(SEL_NF)       ; 大きさ（4バイト）、更新した時刻と年月日（4バイト。23行目に出す）
        CALL SEL_FIPTR
        EX DE,HL
        LD HL,SEL_DTA+1+1CH
        LD BC,4
        LDIR
        LD HL,SEL_DTA+1+16H
        LD C,4
        LDIR
        LD HL,SEL_NF
        INC (HL)
        RET

; ---- 曲を HDD から読む（HL = 曲の名前8文字）----
; 演奏を止め、.X21 を開いて先頭部分を確かめ、本体を ZX_BUF に少しずつ読んではバンクRAM に写す。
; 読めたら演奏画面に戻り、曲と同じ名前の .P21 があれば読んで、開始位置から演奏を始める
SEL_LOAD:
        LD (SEL_LNAME),HL
        LD DE,SEL_SNAME     ; 名前とフォルダを控える（曲と同じ名前の .P21 を探すため）
        LD BC,8
        LDIR
        LD A,(SEL_DRV)
        LD (SEL_SDRV),A
        LD (SEL_ODRV),A
        LD HL,(SEL_CLU)
        LD (SEL_SCLU),HL
        LD (SEL_OCLU),HL
        CALL X_HALT
        XOR A
        LD (X_MODE),A
        LD DE,SEL_MSG_LDSONG
        CALL X_PRSTR
        CALL X_CRLF
        ; FCB：ドライブ、名前、X21、開いているフォルダ（+14 ＝ クラスタ番号 ＋ 1）
        LD HL,SEL_SNAME
        CALL SEL_FCBNEW
        LD BC,8
        LDIR
        LD HL,SEL_EXT
        LD BC,3
        LDIR
        LD DE,SEL_FCB
        LD C,0FH
        CALL SEL_BDOS
        INC A
        JP Z,SEL_LOAD_FE0   ; 開けなかった
        ; 長さ（16MB 未満）。先頭部分の長さとの照合は X_CHKHDR
        LD HL,(SEL_FCB+16)
        LD (X_LEN),HL
        LD A,(SEL_FCB+18)
        LD (X_LEN+2),A
        LD A,(SEL_FCB+19)
        OR A
        JP NZ,SEL_LOAD_NX
        CALL PG_LDSTART     ; 進み具合の %
        LD HL,1             ; レコードの大きさは1バイト
        LD (SEL_FCB+14),HL
        LD HL,0
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        LD DE,X_HDR
        LD HL,64
        CALL SEL_FREAD
        JP C,SEL_LOAD_NX
        CALL X_CHKHDR
        JP C,SEL_LOAD_NX
        ; ここから前の曲は使えない
        XOR A
        LD (X_SONGOK),A
        LD (ENG_STATE),A
        LD HL,(X_DST)
        LD A,(X_DST+2)
        CALL ENG_POS
        LD (X_RBANK),A
        LD (X_RPTR),HL
        LD HL,0FFFFH
        LD (SEL_CRC),HL
        LD HL,(X_HDR+21)
        LD (SEL_REM),HL
        LD A,(X_HDR+23)
        LD (SEL_REM+2),A
SEL_LOAD_1:
        ; 1回に読む長さ：残りが ZX_BUF（$0E00）より多ければ $0E00
        LD HL,(SEL_REM)
        LD A,(SEL_REM+2)
        OR A
        JR NZ,SEL_LOAD_2
        LD A,H
        OR L
        JR Z,SEL_LOAD_3
        LD DE,0E00H
        OR A
        SBC HL,DE
        ADD HL,DE
        JR C,SEL_LOAD_2B
SEL_LOAD_2:
        LD HL,0E00H
SEL_LOAD_2B:
        PUSH HL
        LD DE,ZX_BUF
        CALL SEL_FREAD
        POP BC
        JP C,SEL_LOAD_FE
        LD HL,(SEL_REM)
        OR A
        SBC HL,BC
        LD (SEL_REM),HL
        LD A,(SEL_REM+2)
        SBC A,0
        LD (SEL_REM+2),A
        LD HL,(SEL_CRC)
        CALL X_BUF2BANK
        LD (SEL_CRC),HL
        CALL PG_LD
        JR SEL_LOAD_1
SEL_LOAD_3:
        CALL SEL_FCLOSE
        LD HL,(SEL_CRC)
        LD DE,(X_HDR+30)
        OR A
        SBC HL,DE
        JP NZ,SEL_LOAD_FE1
        JP SEL_FINISH

; ---- .P21 を読む----
; 一覧で選んだ .P21（HL = 名前8文字）。演奏中なら止めて読み、演奏画面に戻る。曲は今のまま
SEL_OPENP21:
        LD DE,SEL_TMPN
        LD BC,8
        LDIR
        LD A,(SEL_DRV)
        LD (SEL_ODRV),A
        LD HL,(SEL_CLU)
        LD (SEL_OCLU),HL
        CALL X_HALT
        XOR A
        LD (X_MODE),A
        LD (X_SEL),A
        LD (SEL_QUIET),A
        CALL SCR_FRAME
        JR SEL_P21LOAD
; 曲を読んだあと：曲と同じフォルダに曲と同じ名前の .P21 があれば読む。なければ何もしない（今の PCM のまま）
SEL_AUTOP21:
        LD HL,SEL_SNAME
        LD DE,SEL_TMPN
        LD BC,8
        LDIR
        LD A,(SEL_SDRV)
        LD (SEL_ODRV),A
        LD HL,(SEL_SCLU)
        LD (SEL_OCLU),HL
        LD A,1
        LD (SEL_QUIET),A
; SEL_TMPN の名前の .P21 を、SEL_ODRV・SEL_OCLU のフォルダから読む。PCM1 と PCM2 の両方を、ファイルの中身に入れ替える
; （空の側は音なし）。見つからなければ、SEL_QUIET = 1 なら何もしない。読めなければメッセージを出して CY = 1
SEL_P21LOAD:
        LD HL,SEL_P21E
        LD DE,SEL_TMPN+8
        LD BC,3
        LDIR
        LD HL,SEL_TMPN
        CALL SEL_FCBNEW
        LD BC,11
        LDIR
        LD DE,SEL_FCB
        LD C,0FH
        CALL SEL_BDOS
        INC A
        JR NZ,SEL_P21_1
        LD A,(SEL_QUIET)
        OR A
        RET NZ
        LD DE,SEL_MSG_NOP21
        JP SEL_NDXERR
SEL_P21_1:
        LD DE,SEL_MSG_LDPCM ; 「LOADING PCM...」
        CALL X_PRSTR
        LD DE,X_MSG_DOTS
        CALL X_PRSTR
        CALL X_CRLF
        LD A,(SEL_FCB+19)   ; 長さ（16MB 未満）
        OR A
        JP NZ,SEL_NDXNG
        CALL PG_LDSTART     ; 進み具合の %
        LD HL,1
        LD (SEL_FCB+14),HL
        LD HL,0
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        LD DE,SEL_P21H      ; 先頭16バイト：「P21F」、版 1、周波数 < 4、PCM1・PCM2 の部分の長さ（3バイトずつ）
        LD HL,16
        CALL SEL_FREAD
        JP C,SEL_NDXNG
        LD HL,SEL_P21H
        LD DE,SEL_MAGIC21
        LD B,4
SEL_P21_2:
        LD A,(DE)
        CP (HL)
        JP NZ,SEL_NDXNG
        INC HL
        INC DE
        DJNZ SEL_P21_2
        LD A,(HL)
        CP 1
        JP NZ,SEL_NDXNG
        LD A,(SEL_P21H+5)
        CP 4
        JP NC,SEL_NDXNG
        LD HL,(SEL_P21H+6)  ; 16 ＋ PCM1 の長さ ＋ PCM2 の長さ ＝ ファイルの長さ
        LD A,(SEL_P21H+8)
        LD C,A
        LD DE,(SEL_P21H+9)
        ADD HL,DE
        LD A,(SEL_P21H+11)
        ADC A,C
        LD C,A
        LD DE,16
        ADD HL,DE
        LD A,C
        ADC A,0
        LD C,A
        LD DE,(SEL_FCB+16)
        OR A
        SBC HL,DE
        JP NZ,SEL_NDXNG
        LD A,(SEL_FCB+18)
        CP C
        JP NZ,SEL_NDXNG
        CALL ENG_PCMSTOPALL
        ; PCM1：部分があれば 16 から読む。なければ PCM1 をすべて無効にする
        LD HL,(SEL_P21H+6)
        LD A,(SEL_P21H+8)
        OR H
        OR L
        JR NZ,SEL_P21_3
        CALL SEL_P1CLR
        JR SEL_P21_4
SEL_P21_3:
        LD HL,16
        LD (SEL_FOFS),HL
        XOR A
        LD (SEL_FOFS+2),A
        LD DE,(SEL_P21H+6)  ; 終わり ＝ 16 ＋ PCM1 の長さ
        ADD HL,DE
        LD (SEL_PEND),HL
        LD A,(SEL_P21H+8)
        ADC A,0
        LD (SEL_PEND+2),A
        LD A,'1'
        CALL SEL_PARTOPEN
        RET C
        CALL SEL_LDPCM1
        RET C
SEL_P21_4:
        ; PCM2：部分があれば PCM1 の部分の後ろから。なければ PCM2 をすべて未登録にする
        LD HL,(SEL_P21H+9)
        LD A,(SEL_P21H+11)
        OR H
        OR L
        JR NZ,SEL_P21_5
        CALL X_P2CLR
        JR SEL_P21_6
SEL_P21_5:
        LD HL,(SEL_P21H+6)  ; 始まり ＝ 16 ＋ PCM1 の長さ
        LD A,(SEL_P21H+8)
        LD DE,16
        ADD HL,DE
        ADC A,0
        LD (SEL_FOFS),HL
        LD (SEL_FOFS+2),A
        LD DE,(SEL_P21H+9)  ; 終わり ＝ 始まり ＋ PCM2 の長さ
        ADD HL,DE
        LD (SEL_PEND),HL
        LD C,A
        LD A,(SEL_P21H+11)
        ADC A,C
        LD (SEL_PEND+2),A
        LD A,'2'
        CALL SEL_PARTOPEN
        RET C
        CALL SEL_LDPCM2
        RET C
SEL_P21_6:
        CALL SEL_FCLOSE
        LD A,(SEL_P21H+5)
        LD (ENG_PCMRATE),A
        LD HL,SEL_TMPN      ; U で保存するときの名前
        LD DE,X_PNAME
        LD BC,8
        LDIR
        CALL X_N2SBUILD
        CALL SCR_PCMLIST
        LD A,1              ; 23行目の PCM の名前と周波数を書き直す
        LD (X_INFO),A
        LD DE,SEL_MSG_LOADOK
        CALL X_PRSTR
        CALL X_CRLF
        OR A
        RET

; PCM1 をすべて無効にする（読んだ .P21 に PCM1 の部分がないとき）
SEL_P1CLR:
        LD HL,PCM_VALID
        LD DE,PCM_VALID+1
        LD BC,63
        LD (HL),0
        LDIR
        XOR A
        LD (X_PAGE),A
        CALL X_NOTE1INIT
        JP SCR_PCMLIST

; 演奏画面に戻り、HDD から読んだ曲として仕上げる（名前は実際のファイル名）
SEL_FINISH:
        XOR A
        LD (X_SEL),A
        CALL SCR_FRAME
        LD HL,SEL_SNAME
        LD DE,X_FNAME
        LD BC,8
        LDIR
        CALL X_SONGSET
        JR NC,SEL_FINISH_1
        XOR A
        LD (X_SONGOK),A
        LD DE,X_MSG_EXPNG
        JP X_PRSTR
SEL_FINISH_1:
        LD DE,SEL_MSG_LOADOK
        CALL X_PRSTR
        CALL X_CRLF
        CALL SEL_AUTOP21
        RET C               ; .P21 が読めなかった：エラーを出したまま止まっている
        ; 自動で演奏を始める。読み込みの間に押されたキーは捨てる（スペースが残っていると、すぐ止まるため）
SEL_FINISH_2:
        LD C,6
        LD E,0FFH
        CALL SEL_BDOS
        OR A
        JR NZ,SEL_FINISH_2
        JP X_PLAY
SEL_LOAD_NX:                ; .X21 でない（前の曲はそのまま）
        CALL SEL_FCLOSE
        LD DE,SEL_MSG_NOTX21
        JR SEL_LOAD_ERR
SEL_LOAD_FE:                ; 読めなかった（前の曲は消えている）
        CALL SEL_FCLOSE
SEL_LOAD_FE1:
        XOR A
        LD (X_SONGOK),A
SEL_LOAD_FE0:
        LD DE,SEL_MSG_FERR
SEL_LOAD_ERR:
        CALL X_PRSTR
        JP X_CRLF

; ---- .P21 の PCM1・PCM2 の部分（.N1X・.N2X と同じ形）を読む----
; PCM1：最大個数が EMM のものと違えば、EMM の PCM をすべて無効にしてから読む。PCM2（.N2X）：周波数か置き場所の表が
; 今のものと違えば、PCM2 をすべて未登録にしてから読む。どちらも、長さとチェックサムが今のものと同じ
; スロットは読まない。エラーで止めたときは CY = 1
SEL_LDPCM1:
        LD A,(SEL_NDXT+5)   ; 最大個数か周波数が違えば、EMM の PCM をすべて無効にする
        LD HL,ENG_PCMRATE
        CP (HL)
        LD (HL),A           ; PCM1 はこの周波数で鳴らす
        LD A,(SEL_NDXT+6)
        LD HL,ENG_PCMMAX
        JR NZ,SEL_LP1_N
        CP (HL)
        JR Z,SEL_LP1_0
SEL_LP1_N:
        LD (HL),A
        LD HL,PCM_VALID
        LD DE,PCM_VALID+1
        LD BC,63
        LD (HL),0
        LDIR
        CALL ENG_PCMTBL
        CALL X_NOTE1INIT
        XOR A
        LD (X_PAGE),A
SEL_LP1_0:
        XOR A
        LD (SEL_SLOT),A
SEL_LP1_1:
        LD A,(SEL_SLOT)
        LD B,A
        LD A,(SEL_NDXT+6)
        CP B
        JP Z,SEL_LP1_9
        CALL SEL_ENTRY      ; SEL_WLEN、SEL_WCRC、SEL_WNOTE
        LD A,(SEL_SLOT)     ; ノート番号：PCM_NOTE + スロット（未登録のスロットも、ファイルのとおり）
        ADD A,40H           ; PCM_NOTE の下位
        LD L,A
        LD H,PCM_NOTE/256
        LD A,(SEL_WNOTE)
        LD (HL),A
        LD HL,(SEL_WLEN)
        LD A,(SEL_WLEN+2)
        OR H
        OR L
        JR NZ,SEL_LP1_2
        LD A,(SEL_SLOT)     ; 未登録
        LD L,A
        LD H,PCM_VALID/256
        LD (HL),0
        JP SEL_LP1_8
SEL_LP1_2:
        ; EMM のものと同じ（受け取り済み、長さとチェックサムが同じ）なら読まない
        LD A,(SEL_SLOT)
        LD L,A
        LD H,PCM_VALID/256
        LD A,(HL)
        OR A
        JR Z,SEL_LP1_3
        CALL SEL_LENPTR     ; HL = PCM_LEN + スロット × 3
        LD DE,SEL_WLEN
        LD B,3
SEL_LP1_2A:
        LD A,(DE)
        CP (HL)
        JR NZ,SEL_LP1_3
        INC HL
        INC DE
        DJNZ SEL_LP1_2A
        CALL SEL_CRCPTR
        LD A,(SEL_WCRC)
        CP (HL)
        JR NZ,SEL_LP1_3
        INC HL
        LD A,(SEL_WCRC+1)
        CP (HL)
        JR NZ,SEL_LP1_3
        CALL SEL_SKIP       ; 読まずに位置だけ進める
        JP SEL_LP1_7
SEL_LP1_3:
        LD A,(SEL_SLOT)     ; 読む：EMM のスロットの先頭（PCM_ADRT）から
        LD L,A
        LD H,PCM_VALID/256
        LD (HL),0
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
        CALL SEL_WSTART
SEL_LP1_4:
        CALL SEL_WCHUNK     ; BC = 読んだ長さ（0 なら終わり）。CY = 1 なら読めない
        JP C,SEL_NDXFE
        LD A,B
        OR C
        JR Z,SEL_LP1_5
        PUSH BC
        LD HL,(SEL_EADR)
        LD A,(SEL_EADR+2)
        LD E,A
        CALL EMM_SETADR
        POP BC
        PUSH BC
        LD HL,(SEL_CRC)
        LD IX,ZX_BUF
SEL_LP1_4A:
        LD A,(IX+0)
        INC IX
        PUSH BC
        LD BC,IO_EMM_D
        OUT (C),A
        CALL CRC_BYTE
        POP BC
        DEC BC
        LD A,B
        OR C
        JR NZ,SEL_LP1_4A
        LD (SEL_CRC),HL
        POP BC
        LD HL,(SEL_EADR)
        ADD HL,BC
        LD (SEL_EADR),HL
        LD A,(SEL_EADR+2)
        ADC A,0
        LD (SEL_EADR+2),A
        JR SEL_LP1_4
SEL_LP1_5:
        ; スロットの波形の後ろを無音（$80）で埋める（受信のときと同じ）
        LD HL,(SEL_EADR)
        LD A,(SEL_EADR+2)
        LD E,A
        CALL EMM_SETADR
        LD HL,(SEL_WLEN)
        LD A,(SEL_WLEN+2)
        LD C,A
        LD A,(PCM_VALID+42H) ; スロットの大きさ（PCM_ADRT のスロット1）
        LD D,A
        LD A,(PCM_VALID+43H)
        LD E,A
        XOR A
        SUB L
        LD L,A
        LD A,D
        SBC A,H
        LD H,A
        LD A,E
        SBC A,C
        EX DE,HL            ; A:DE = 埋める長さ
        LD (SEL_FILLH),A
        LD BC,IO_EMM_D
        LD L,80H
        JR SEL_LP1_5B
SEL_LP1_5A:
        OUT (C),L
        DEC DE
SEL_LP1_5B:
        LD A,D
        OR E
        JR NZ,SEL_LP1_5A
        LD A,(SEL_FILLH)
        OR A
        JR Z,SEL_LP1_6
        DEC A
        LD (SEL_FILLH),A
        JR SEL_LP1_5A
SEL_LP1_6:
        LD HL,(SEL_CRC)     ; スロットのチェックサム
        LD DE,(SEL_WCRC)
        OR A
        SBC HL,DE
        JP NZ,SEL_NDXFE1
        LD A,(SEL_SLOT)     ; 受け取り済みにし、長さ・チェックサムを控える
        LD L,A
        LD H,PCM_VALID/256
        LD (HL),1
        CALL SEL_LENPTR
        EX DE,HL
        LD HL,SEL_WLEN
        LD BC,3
        LDIR
        CALL SEL_CRCPTR
        LD DE,(SEL_WCRC)
        LD (HL),E
        INC HL
        LD (HL),D
SEL_LP1_7:
SEL_LP1_8:
        LD HL,SEL_SLOT
        INC (HL)
        JP SEL_LP1_1
SEL_LP1_9:
        LD A,(SEL_NDXT+5)
        LD (ENG_PCMRATE),A
        OR A
        RET

SEL_LDPCM2:
        ; 周波数か置き場所の表が今のものと違えば、今のものにする（PCM2 はすべて未登録になる）
        LD A,(SEL_P2RT+1)
        ADD A,A
        ADD A,2
        LD B,A
        LD HL,SEL_P2RT
        LD DE,X_P2RT
SEL_LP2_A:
        LD A,(DE)
        CP (HL)
        JR NZ,SEL_LP2_B
        INC HL
        INC DE
        DJNZ SEL_LP2_A
        JR SEL_LP2_0
SEL_LP2_B:
        CALL ENG_PCM2STOP
        LD HL,SEL_P2RT
        CALL X_P2SETRT
SEL_LP2_0:
        XOR A
        LD (SEL_SLOT),A
SEL_LP2_1:
        LD A,(SEL_SLOT)
        LD (X_P2I),A
        LD B,A
        LD A,(X_P2MAX)
        CP B
        JP Z,SEL_LP2_9
        CALL SEL_ENTRY      ; SEL_WLEN、SEL_WCRC、SEL_WNOTE
        LD A,(SEL_SLOT)     ; ノート番号：P2_NOTE + スロット（未登録のスロットも、ファイルのとおり）
        ADD A,80H           ; P2_NOTE の下位
        LD L,A
        LD H,P2_NOTE/256
        LD A,(SEL_WNOTE)
        LD (HL),A
        LD (X_P2SH+1),A     ; ノート番号・長さ・チェックサムを X_P2SH に（X_P2DONE が使う）
        LD HL,(SEL_WLEN)
        LD (X_P2SH+2),HL
        LD HL,(SEL_WCRC)
        LD (X_P2SH+5),HL
        CALL X_P2ENTP       ; 表のこのスロットの場所 → SEL_P2E
        LD (SEL_P2E),HL
        LD HL,(SEL_WLEN)
        LD A,(SEL_WLEN+2)
        OR A
        JP NZ,SEL_NDXNG
        OR H
        OR L
        JR NZ,SEL_LP2_2
        CALL SEL_P2OFF      ; 未登録
        CALL SEL_P2LP
        XOR A
        LD (HL),A
        INC HL
        LD (HL),A
        JP SEL_LP2_8
SEL_LP2_2:
        LD A,(X_P2I)        ; 長さ ≦ 容量 × 1024（容量の4倍が中位の上限）
        ADD A,A
        LD E,A
        LD D,0
        LD IX,X_P2RT+3
        ADD IX,DE
        LD A,(IX+0)
        ADD A,A
        ADD A,A
        CP H
        JP C,SEL_NDXNG
        JR NZ,SEL_LP2_2A
        LD A,L
        OR A
        JP NZ,SEL_NDXNG
SEL_LP2_2A:
        ; GRAM のものと同じ（受け取り済み、長さとチェックサムが同じ）なら読まない
        LD HL,(SEL_P2E)
        LD DE,5
        ADD HL,DE
        LD A,(HL)
        OR A
        JR Z,SEL_LP2_3
        CALL SEL_P2LP
        LD DE,(SEL_WLEN)
        CALL SEL_CPDE
        JR NZ,SEL_LP2_3
        LD DE,X_P2SLOTS*2-1
        ADD HL,DE
        LD DE,(SEL_WCRC)
        CALL SEL_CPDE
        JR NZ,SEL_LP2_3
        CALL SEL_SKIP
        JR SEL_LP2_7
SEL_LP2_3:
        CALL SEL_P2OFF      ; 読み終わるまで使えない
        LD HL,(SEL_P2E)
        LD E,(HL)           ; GRAM の番地
        INC HL
        LD D,(HL)
        INC HL
        LD (SEL_EADR),DE
        LD A,(HL)           ; バンク
        CALL PX_SETGB
        CALL SEL_WSTART
SEL_LP2_4:
        CALL SEL_WCHUNK
        JP C,SEL_LP2_FE
        LD A,B
        OR C
        JR Z,SEL_LP2_6
        LD HL,(SEL_CRC)
        LD IX,ZX_BUF
        LD DE,(SEL_EADR)
SEL_LP2_5:
        LD A,(IX+0)
        INC IX
        PUSH BC
        LD B,D
        LD C,E
        OUT (C),A
        INC DE
        CALL CRC_BYTE
        POP BC
        DEC BC
        LD A,B
        OR C
        JR NZ,SEL_LP2_5
        LD (SEL_CRC),HL
        LD (SEL_EADR),DE
        JR SEL_LP2_4
SEL_LP2_6:
        XOR A
        CALL PX_SETGB
        LD HL,(SEL_CRC)
        LD DE,(SEL_WCRC)
        OR A
        SBC HL,DE
        JP NZ,SEL_NDXFE1
SEL_LP2_7:
        CALL X_P2DONE       ; 使えるようにし、ティック数・長さ・チェックサム・名前を控える
SEL_LP2_8:
        LD HL,SEL_SLOT
        INC (HL)
        JP SEL_LP2_1
SEL_LP2_9:
        OR A
        RET
SEL_LP2_FE:
        XOR A
        CALL PX_SETGB
        JP SEL_NDXFE

; PCM2 の表のスロット（SEL_P2E）を使えなくする
SEL_P2OFF:
        LD HL,(SEL_P2E)
        LD DE,5
        ADD HL,DE
        LD (HL),0
        RET
; X_P2LENS + スロット（X_P2I）× 2 → HL
SEL_P2LP:
        LD A,(X_P2I)
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2LENS
        ADD HL,DE
        RET
; (HL) の2バイトと DE を比べる（同じなら Z = 1。HL は2バイト目を指して戻る）
SEL_CPDE:
        LD A,(HL)
        INC HL
        CP E
        RET NZ
        LD A,(HL)
        CP D
        RET

; 開いている NDX のスロット SEL_SLOT の、長さ（SEL_WLEN）・チェックサム（SEL_WCRC）・ノート番号（SEL_WNOTE）。
; 表は、スロットごとの表（個数 × 6）・チェックサム（個数 × 2）・ノート番号（個数）の順（形式の版3 で名前をなくした）
SEL_ENTRY:
        LD A,(SEL_SLOT)     ; 表：SEL_NDXT + 16 + スロット × 6 の +3
        LD L,A
        LD H,0
        ADD HL,HL
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,SEL_NDXT+16+3
        ADD HL,DE
        LD DE,SEL_WLEN
        LD BC,3
        LDIR
        LD A,(SEL_NDXT+6)   ; チェックサム：SEL_NDXT + 16 + 個数 × 6 + スロット × 2
        LD L,A
        LD H,0
        ADD HL,HL
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,SEL_NDXT+16
        ADD HL,DE
        LD A,(SEL_SLOT)
        LD E,A
        LD D,0
        ADD HL,DE
        ADD HL,DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD (SEL_WCRC),DE
        LD A,(SEL_NDXT+6)   ; ノート番号：SEL_NDXT + 16 + 個数 × 8 ＋ スロット
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD DE,SEL_NDXT+16
        ADD HL,DE
        LD A,(SEL_SLOT)
        LD E,A
        LD D,0
        ADD HL,DE
        LD A,(HL)
        LD (SEL_WNOTE),A
        RET

; PCM_LEN + スロット × 3 → HL
SEL_LENPTR:
        LD A,(SEL_SLOT)
        LD L,A
        LD H,0
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,PCM_LEN
        ADD HL,DE
        RET
; PCM_CRC + スロット × 2 → HL
SEL_CRCPTR:
        LD A,(SEL_SLOT)
        ADD A,A
        LD L,A
        LD H,0
        LD DE,PCM_CRC
        ADD HL,DE
        RET

; 波形を読み始める（残り SEL_WLEN、CRC の初期値）
SEL_WSTART:
        LD HL,(SEL_WLEN)
        LD (SEL_REM),HL
        LD A,(SEL_WLEN+2)
        LD (SEL_REM+2),A
        LD HL,0FFFFH
        LD (SEL_CRC),HL
        RET
; 残りから ZX_BUF に読む（$0E00 まで）→ BC = 読んだ長さ（0 なら終わり）。読めなければ CY = 1
SEL_WCHUNK:
        LD BC,0
        LD HL,(SEL_REM)
        LD A,(SEL_REM+2)
        OR A
        JR NZ,SEL_WCHUNK_1
        LD A,H
        OR L
        RET Z
        LD DE,0E00H
        OR A
        SBC HL,DE
        ADD HL,DE
        JR C,SEL_WCHUNK_2
SEL_WCHUNK_1:
        LD HL,0E00H
SEL_WCHUNK_2:
        PUSH HL
        LD DE,ZX_BUF
        CALL SEL_FREAD
        POP BC
        RET C
        LD HL,(SEL_REM)
        OR A
        SBC HL,BC
        LD (SEL_REM),HL
        LD A,(SEL_REM+2)
        SBC A,0
        LD (SEL_REM+2),A
        OR A
        JP PG_LD
; 読まずに SEL_WLEN だけ位置を進める
SEL_SKIP:
        LD HL,(SEL_FOFS)
        LD DE,(SEL_WLEN)
        ADD HL,DE
        LD (SEL_FOFS),HL
        LD A,(SEL_WLEN+2)
        LD B,A
        LD A,(SEL_FOFS+2)
        ADC A,B
        LD (SEL_FOFS+2),A
        JP PG_LD

; 開いている .P21 の、SEL_FOFS からの部分（.N1X・.N2X と同じ形。終わりは SEL_PEND）の先頭部分と表を SEL_NDXT に読む。
; A = '1'／'2'。形がおかしければメッセージを出して CY = 1（ファイルは閉じる）
SEL_PARTOPEN:
        LD (SEL_PCHAR),A
        LD DE,SEL_NDXT      ; 先頭16バイト
        LD HL,16
        CALL SEL_FREAD
        JP C,SEL_NDXNG
        LD HL,SEL_NDXT      ; 「X21P」、形式の版 3、周波数 < 4、種類（PCM1：1、PCM2：2）
        LD DE,SEL_MAGICP
        LD B,4
SEL_NDXOPEN_1:
        LD A,(DE)
        CP (HL)
        JP NZ,SEL_NDXNG
        INC HL
        INC DE
        DJNZ SEL_NDXOPEN_1
        LD A,(HL)
        CP 3
        JP NZ,SEL_NDXNG
        LD A,(SEL_NDXT+5)
        CP 4
        JP NC,SEL_NDXNG
        LD A,(SEL_PCHAR)
        SUB '0'
        LD HL,SEL_NDXT+7
        CP (HL)
        JP NZ,SEL_NDXNG
        CP 2
        JR Z,SEL_NDXOPEN_P2
        LD A,(SEL_NDXT+6)   ; PCM1：最大個数 8／16／32／64
        CP 8
        JR Z,SEL_NDXOPEN_2
        CP 16
        JR Z,SEL_NDXOPEN_2
        CP 32
        JR Z,SEL_NDXOPEN_2
        CP 64
        JP NZ,SEL_NDXNG
        JR SEL_NDXOPEN_2
SEL_NDXOPEN_P2:             ; PCM2：スロットの数 1〜24、続けて置き場所の表（スロットの数 × 2）を SEL_P2RT に
        LD A,(SEL_NDXT+5)
        LD (SEL_P2RT),A
        LD A,(SEL_NDXT+6)
        LD (SEL_P2RT+1),A
        OR A
        JP Z,SEL_NDXNG
        CP X_P2SLOTS+1
        JP NC,SEL_NDXNG
        ADD A,A
        LD L,A
        LD H,0
        LD DE,SEL_P2RT+2
        CALL SEL_FREAD
        JP C,SEL_NDXNG
        LD HL,SEL_P2RT+2
        LD A,(SEL_P2RT+1)
        LD B,A
        CALL X_CHKPT
        JP C,SEL_NDXNG
        LD A,(SEL_NDXT+6)
SEL_NDXOPEN_2:
        LD L,A              ; 表（個数 × 9）
        LD H,0
        LD E,L
        LD D,H
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,DE
        LD DE,SEL_NDXT+16
        CALL SEL_FREAD
        JP C,SEL_NDXNG
        ; 長さ ＝ 16 ＋（PCM2 は置き場所の表）＋ 個数 × 9 ＋ 波形の合計
        LD HL,(SEL_FOFS)
        LD (SEL_REM),HL
        LD A,(SEL_FOFS+2)
        LD (SEL_REM+2),A
        XOR A
        LD (SEL_SLOT),A
SEL_NDXOPEN_3:
        LD A,(SEL_SLOT)
        LD B,A
        LD A,(SEL_NDXT+6)
        CP B
        JR Z,SEL_NDXOPEN_4
        CALL SEL_ENTRY
        LD HL,(SEL_REM)
        LD DE,(SEL_WLEN)
        ADD HL,DE
        LD (SEL_REM),HL
        LD A,(SEL_WLEN+2)
        LD B,A
        LD A,(SEL_REM+2)
        ADC A,B
        LD (SEL_REM+2),A
        LD HL,SEL_SLOT
        INC (HL)
        JR SEL_NDXOPEN_3
SEL_NDXOPEN_4:
        LD HL,(SEL_REM)
        LD DE,(SEL_PEND)
        OR A
        SBC HL,DE
        JR NZ,SEL_NDXNG
        LD A,(SEL_REM+2)
        LD B,A
        LD A,(SEL_PEND+2)
        CP B
        JR NZ,SEL_NDXNG
        OR A                ; CY = 0
        RET
SEL_NDXNG:
        LD DE,SEL_MSG_NOTNDX
SEL_NDXCLOSE:
        PUSH DE
        CALL SEL_FCLOSE
        POP DE
SEL_NDXERR:                 ; DE のメッセージを出し、CY = 1 で戻る
        CALL X_PRSTR
        CALL X_CRLF
        SCF
        RET
SEL_NDXFE1:                 ; 読めなかった・チェックサムが合わない（そのスロットは使えない）
SEL_NDXFE:
        LD DE,SEL_MSG_FERR
        JR SEL_NDXCLOSE

; SEL_FCB を消して、ドライブと開いているフォルダを入れる → DE = SEL_FCB+1（HL は保つ）
SEL_FCBNEW:
        PUSH HL
        LD HL,SEL_FCB
        LD B,40
SEL_FCBNEW_1:
        LD (HL),0
        INC HL
        DJNZ SEL_FCBNEW_1
        LD A,(SEL_ODRV)
        INC A
        LD (SEL_FCB),A
        LD HL,(SEL_OCLU)
        INC HL
        LD (SEL_FCB+14),HL
        POP HL
        LD DE,SEL_FCB+1
        RET

; A 番目のファイルの拡張子「.X21」などを書く
SEL_PREXT:
        CALL SEL_TPTR
        LD A,(HL)
        LD E,A
        ADD A,A
        ADD A,E
        LD E,A
        LD D,0
        LD HL,SEL_EXTS
        ADD HL,DE
        PUSH HL
        LD A,'.'
        CALL SCR_CHR
        POP HL
        LD B,3
        JP SCR_N

; 開いたファイルの今の位置（SEL_FOFS）から HL バイトを DE に読み、位置を進める。全部読めなければ CY = 1
SEL_FREAD:
        PUSH HL
        LD C,1AH            ; DTA
        CALL SEL_BDOS
        LD HL,(SEL_FOFS)    ; ランダムレコード（4バイト）
        LD (SEL_FCB+33),HL
        LD A,(SEL_FOFS+2)
        LD L,A
        LD H,0
        LD (SEL_FCB+35),HL
        POP HL
        PUSH HL
        LD DE,SEL_FCB
        LD C,27H
        CALL SEL_BDOS
        POP DE
        OR A
        SCF
        RET NZ
        OR A                ; 読めた長さが頼んだ長さか
        SBC HL,DE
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

SEL_FCLOSE:
        LD DE,SEL_FCB
        LD C,10H
        JP SEL_BDOS

; A 番目のフォルダ → HL（SEL_DIRS + A × 13。DE を壊す）
SEL_DPTR:
        LD L,A
        LD H,0
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        ADD HL,HL
        ADD HL,HL
        ADD HL,DE
        LD DE,SEL_DIRS
        ADD HL,DE
        RET
; A 番目のファイルの種類の置き場所 → HL（SEL_FTYPE + A。DE を壊す）
SEL_TPTR:
        LD E,A
        LD D,0
        LD HL,SEL_FTYPE
        ADD HL,DE
        RET
; A 番目のフォルダの日時 → HL（SEL_DINFO + A × 4。DE を壊す）
SEL_DIPTR:
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        LD DE,SEL_DINFO
        ADD HL,DE
        RET
; A 番目の曲の大きさと日時 → HL（SEL_FINFO + A × 8。DE を壊す）
SEL_FIPTR:
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD DE,SEL_FINFO
        ADD HL,DE
        RET
; A 番目の曲 → HL（SEL_FILES + A × 8。DE を壊す）
SEL_FPTR:
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD DE,SEL_FILES
        ADD HL,DE
        RET

; ---- 画面 ----
SEL_DRAWALL:
        CALL SCR_CLS
        CALL X_CRLF
        LD DE,0001H
        CALL SCR_AT
        LD DE,X_MSG_TITLE
        CALL SCR_STR
        CALL SEL_DRAWPATH
        CALL SEL_DRAWLIST
        LD HL,SEL_KEYS
        LD A,(SEL_SAVE)     ; 保存先を選ぶ間は、2行目に「SAVE SONG(X21 FILE)」、25行目に「W:SAVE HERE」
        OR A
        JR Z,SEL_DRAWALL_2
        LD DE,SEL_MSG_SVSONG
        LD B,'W'
        DEC A
        JR Z,SEL_DRAWALL_1
        LD DE,SEL_MSG_SVPCM
        LD B,'U'
SEL_DRAWALL_1:
        LD A,B
        LD (SEL_KEYSV_K),A
        PUSH DE
        LD DE,0102H        ; 2行目（1行目の右は負荷の表示）
        CALL SCR_AT
        LD A,SCR_C4
        LD (SCR_ATTR),A
        POP DE
        CALL SCR_STR
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD HL,SEL_KEYSV
SEL_DRAWALL_2:
        CALL SCR_GUIDE
        JP SEL_RETGUIDE

; 2行目「DRIVE A:  \MUSIC\STAGE」
SEL_DRAWPATH:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD D,2
        CALL SCR_CLRROW
        LD DE,0202H
        CALL SCR_AT
        LD DE,SEL_MSG_DRIVE
        CALL SCR_STR
        LD A,(SEL_DRV)
        ADD A,'A'
        CALL SCR_CHR
        LD DE,SEL_MSG_COLON
        CALL SCR_STR
        LD HL,SEL_PATH
        LD A,(SEL_PLEN)
        CP SEL_PATHW+1
        JR C,SEL_DRAWPATH_1
        PUSH AF
        LD DE,SEL_MSG_DOTS  ; 長ければ左を切る
        CALL SCR_STR
        POP AF
        SUB SEL_PATHW-3
        LD E,A
        LD D,0
        ADD HL,DE
        LD A,SEL_PATHW-3
SEL_DRAWPATH_1:
        LD B,A
        JP SCR_N

; 一覧（表示中のページ）を書き、カーソルを付ける
SEL_DRAWLIST:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        CALL SEL_PAGES
        LD (SEL_PGS),DE
        LD D,SEL_TOP
SEL_DRAWLIST_0:
        PUSH DE
        CALL SCR_CLRROW
        POP DE
        PUSH DE
        LD E,17             ; フォルダと曲の区切り
        CALL SCR_AT
        LD A,'|'
        CALL SCR_CHR
        POP DE
        INC D
        LD A,D
        CP SEL_TOP+SEL_ROWS
        JR NZ,SEL_DRAWLIST_0
        ; フォルダ「BOSS     <DIR>」
        LD A,(SEL_PGS)      ; ページの先頭 = ページ × 15
        LD C,A
        LD B,SEL_ROWS
        XOR A
SEL_DRAWLIST_1:
        ADD A,C
        DJNZ SEL_DRAWLIST_1
        LD C,A              ; C = 番号
        LD B,0              ; B = 行
SEL_DRAWLIST_2:
        LD A,(SEL_ND)
        CP C
        JR Z,SEL_DRAWLIST_4
        JR C,SEL_DRAWLIST_4
        PUSH BC
        LD A,B
        ADD A,SEL_TOP
        LD D,A
        LD E,2
        CALL SCR_AT
        LD A,C
        CALL SEL_DPTR
        LD B,8
        CALL SCR_N
        LD A,' '
        CALL SCR_CHR
        LD DE,SEL_MSG_DIR
        CALL SCR_STR
        POP BC
        INC C
        INC B
        LD A,B
        CP SEL_ROWS
        JR NZ,SEL_DRAWLIST_2
SEL_DRAWLIST_4:
        ; 曲「STAGE1  .X21」（4列）
        LD A,(SEL_PGS+1)    ; ページの先頭 = ページ × 60
        LD C,A
        LD B,SEL_FPAGE
        XOR A
        INC C
        DEC C
        JR Z,SEL_DRAWLIST_6
SEL_DRAWLIST_5:
        ADD A,C
        DJNZ SEL_DRAWLIST_5
SEL_DRAWLIST_6:
        LD C,A              ; C = 番号
        LD B,0              ; B = ページの中の位置
SEL_DRAWLIST_7:
        LD A,(SEL_NF)
        CP C
        JR Z,SEL_DRAWLIST_9
        JR C,SEL_DRAWLIST_9
        PUSH BC
        LD A,SCR_WHITE      ; .X21 も .P21 も開けるので白
        LD (SCR_ATTR),A
        LD A,B
        CALL SEL_FAT        ; 「>」の位置
        INC E
        CALL SCR_AT
        LD A,C
        CALL SEL_FPTR
        LD B,8
        CALL SCR_N
        POP BC
        PUSH BC
        LD A,C
        CALL SEL_PREXT
        POP BC
        INC C
        JR Z,SEL_DRAWLIST_9
        INC B
        LD A,B
        CP SEL_FPAGE
        JR NZ,SEL_DRAWLIST_7
SEL_DRAWLIST_9:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        JP SEL_MARKON

; ページの中の位置 A（0〜59）の曲の「>」の位置 → D 行 E 桁（行 = 4 + A ÷ 4、桁 = 20 + (A AND 3) × 15）
SEL_FAT:
        LD E,A
        RRCA
        RRCA
        AND 3FH
        ADD A,SEL_TOP
        LD D,A
        LD A,E
        AND 3
        LD E,A
        ADD A,A
        ADD A,A
        ADD A,A
        ADD A,A
        SUB E               ; × 15
        ADD A,SEL_FX
        LD E,A
        RET

; 表示するページ → E = フォルダのページ（番号 ÷ 15）、D = 曲のページ（番号 ÷ 60）
SEL_PAGES:
        LD A,(SEL_DI)
        LD E,-1
SEL_PAGES_1:
        INC E
        SUB SEL_ROWS
        JR NC,SEL_PAGES_1
        LD A,(SEL_FI)
        LD D,-1
SEL_PAGES_2:
        INC D
        SUB SEL_FPAGE
        JR NC,SEL_PAGES_2
        RET

; 25行目の「RETURN:OPEN」（.X21・.P21・フォルダはどれも開ける）と「DEL:DELETE」の色
SEL_RETGUIDE:
        LD DE,SCR_KEYROW*256+15
        CALL SCR_AT
        LD A,SCR_C4
        LD (SCR_ATTR),A
        LD DE,SEL_MSG_RET
        CALL SCR_STR
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD DE,SEL_MSG_OPEN
        CALL SCR_STR
        LD A,(SEL_SAVE)     ; 保存先を選ぶ間は、カーソルがファイルの列にあれば「RETURN:OPEN」をグレーにする
        OR A
        JR Z,SEL_RETGUIDE_D
        LD A,(SEL_AREA)
        OR A
        RET Z
        LD DE,SCR_KEYROW*256+15
        CALL SCR_AT
        LD A,SCR_GREY
        LD B,11
        JP SCR_COLOR
SEL_RETGUIDE_D:
        ; 「DEL:DELETE」（41〜50桁目）も、カーソルがフォルダの列にある間（消せない）はグレーにする
        LD DE,SCR_KEYROW*256+41
        CALL SCR_AT
        LD A,(SEL_AREA)
        OR A
        JR Z,SEL_RETGUIDE_3
        LD A,(SEL_NF)
        OR A
        JR Z,SEL_RETGUIDE_3
        LD A,SCR_C4
        LD B,4
        CALL SCR_COLOR
        LD E,45
        CALL SCR_AT
        LD A,SCR_WHITE
        LD B,6
        JP SCR_COLOR
SEL_RETGUIDE_3:
        LD A,SCR_GREY
        LD B,10
        JP SCR_COLOR
; カーソル「>」を付ける／消す
SEL_MARKON:
        CALL SEL_RETGUIDE
        CALL SEL_INFO
        LD A,'>'
        JR SEL_MARK
SEL_MARKOFF:
        LD A,' '
SEL_MARK:
        PUSH AF
        LD A,(SEL_AREA)
        OR A
        JR NZ,SEL_MARK_F
        LD A,(SEL_ND)
        OR A
        JR Z,SEL_MARK_9
        LD A,(SEL_DI)       ; 行 = 4 + 番号 ÷ 15 の余り、桁 1
SEL_MARK_1:
        SUB SEL_ROWS
        JR NC,SEL_MARK_1
        ADD A,SEL_ROWS+SEL_TOP
        LD D,A
        LD E,1
        JR SEL_MARK_2
SEL_MARK_F:
        LD A,(SEL_NF)
        OR A
        JR Z,SEL_MARK_9
        LD A,(SEL_FI)
SEL_MARK_3:
        SUB SEL_FPAGE
        JR NC,SEL_MARK_3
        ADD A,SEL_FPAGE
        CALL SEL_FAT
SEL_MARK_2:
        CALL SCR_AT
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        POP AF
        JP SCR_CHR
SEL_MARK_9:
        POP AF
        RET

; ---- 23行目：カーソルのあるファイルの名前・大きさ・更新した日時----
; 「 SONG1.X21          12,345 BYTES   2026-11-22 16:27」。フォルダは大きさを出さない。日時は LSX-Dodgers が
; ディレクトリエントリに書いた更新の日時（作った日時は残っていない）
SEL_INFOROW EQU 22
SEL_INFO:
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD D,SEL_INFOROW
        CALL SCR_CLRROW
        LD A,(SEL_AREA)
        OR A
        JR NZ,SEL_INFO_F
        LD A,(SEL_ND)
        OR A
        RET Z
        LD A,(SEL_DI)
        PUSH AF
        CALL SEL_DPTR
        CALL SEL_INFONM
        POP AF
        CALL SEL_DIPTR
        JR SEL_INFO_D
SEL_INFO_F:
        LD A,(SEL_NF)
        OR A
        RET Z
        CALL SEL_CURNAME
        LD HL,SEL_INFN
        CALL SEL_INFONM
        LD A,(SEL_FI)
        CALL SEL_FIPTR
        LD DE,SEL_NUM
        LD BC,4
        LDIR
        PUSH HL
        LD DE,SEL_INFOROW*256+15
        CALL SCR_AT
        CALL SEL_PRSIZE
        LD DE,SEL_MSG_BYTES
        CALL SCR_STR
        POP HL
SEL_INFO_D:
        LD DE,SEL_INFOROW*256+37
        CALL SCR_AT
        JP SEL_PRDATE
; HL の名前と拡張子11文字を「NAME.EXT」の形で書く
SEL_INFONM:
        LD DE,SEL_NAME
        CALL SEL_FMT
        LD HL,SEL_NAME
        JP SCR_N

; カーソルのある曲の名前8文字と拡張子3文字 → SEL_INFN
SEL_CURNAME:
        LD A,(SEL_FI)
        PUSH AF
        CALL SEL_FPTR
        LD DE,SEL_INFN
        LD BC,8
        LDIR
        POP AF
        CALL SEL_TPTR
        LD A,(HL)
        LD C,A
        ADD A,A
        ADD A,C
        LD C,A
        LD B,0
        LD HL,SEL_EXTS
        ADD HL,BC
        LD DE,SEL_INFN+8
        LD C,3
        LDIR
        RET

; SEL_NUM（4バイト）を、3桁ごとに「,」を入れ、上の桁の0を空白にして13文字で書く
SEL_PRSIZE:
        LD HL,SEL_P10
        LD C,10             ; 残りの桁の数
        LD E,' '            ; 区切りに書く文字（0でない桁を書いたら「,」）
SEL_PRSIZE_1:
        LD D,'0'
SEL_PRSIZE_2:
        CALL SEL_SUB32
        JR C,SEL_PRSIZE_3
        INC D
        JR SEL_PRSIZE_2
SEL_PRSIZE_3:
        LD A,C
        DEC A
        JR Z,SEL_PRSIZE_4   ; 1の位は0でも書く
        LD A,D
        CP '0'
        JR NZ,SEL_PRSIZE_4
        LD A,E
        CP ','
        LD A,D
        JR Z,SEL_PRSIZE_5
        LD A,' '
        JR SEL_PRSIZE_5
SEL_PRSIZE_4:
        LD E,','
        LD A,D
SEL_PRSIZE_5:
        CALL SCR_CHR
        LD A,C              ; 残りが 9・6・3 桁なら区切り
        CP 10
        JR Z,SEL_PRSIZE_6
        CP 7
        JR Z,SEL_PRSIZE_6
        CP 4
        JR NZ,SEL_PRSIZE_7
SEL_PRSIZE_6:
        LD A,E
        CALL SCR_CHR
SEL_PRSIZE_7:
        INC HL
        INC HL
        INC HL
        INC HL
        DEC C
        JR NZ,SEL_PRSIZE_1
        RET
; SEL_NUM から (HL) の4バイトを引く。引けなければ CY = 1 で元のまま（A, B を壊す）
SEL_SUB32:
        PUSH HL
        PUSH DE
        LD DE,SEL_NUM
        LD B,4
        OR A
SEL_SUB32_1:
        LD A,(DE)
        SBC A,(HL)
        LD (DE),A
        INC DE
        INC HL
        DJNZ SEL_SUB32_1
        POP DE
        POP HL
        RET NC
        PUSH HL
        PUSH DE
        LD DE,SEL_NUM
        LD B,4
        OR A
SEL_SUB32_2:
        LD A,(DE)
        ADC A,(HL)
        LD (DE),A
        INC DE
        INC HL
        DJNZ SEL_SUB32_2
        POP DE
        POP HL
        SCF
        RET
SEL_P10:    DW 0CA00H,3B9AH, 0E100H,05F5H, 9680H,0098H, 4240H,000FH, 86A0H,0001H
            DW 10000,0, 1000,0, 100,0, 10,0, 1,0

; HL の時刻（2バイト）と年月日（2バイト。ディレクトリエントリの形）を「2026-11-22 16:27」と書く
SEL_PRDATE:
        LD E,(HL)
        INC HL
        LD D,(HL)
        INC HL
        PUSH DE
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD A,D              ; 年（bit15〜9 ＝ 年 − 1980）
        SRL A
        ADD A,80
        LD C,'1'
        LD B,'9'
        CP 100
        JR C,SEL_PRDATE_1
        SUB 100
        LD C,'2'
        LD B,'0'
SEL_PRDATE_1:
        PUSH AF
        LD A,C
        CALL SCR_CHR
        LD A,B
        CALL SCR_CHR
        POP AF
        CALL SCR_DEC2
        LD A,'-'
        CALL SCR_CHR
        CALL SEL_SHR5       ; 月（bit8〜5）
        AND 0FH
        CALL SCR_DEC2
        LD A,'-'
        CALL SCR_CHR
        LD A,E              ; 日（bit4〜0）
        AND 1FH
        CALL SCR_DEC2
        LD A,' '
        CALL SCR_CHR
        POP DE
        LD A,D              ; 時（bit15〜11）
        RRCA
        RRCA
        RRCA
        AND 1FH
        CALL SCR_DEC2
        LD A,':'
        CALL SCR_CHR
        CALL SEL_SHR5       ; 分（bit10〜5）
        AND 3FH
        JP SCR_DEC2
; A = DE を右に5ビットずらした下位バイト（B を壊す）
SEL_SHR5:
        PUSH DE
        LD B,5
SEL_SHR5_1:
        SRL D
        RR E
        DJNZ SEL_SHR5_1
        LD A,E
        POP DE
        RET

; ---- DEL：カーソルのあるファイルを消す----
; 曲を選ぶ間だけ。フォルダは消さない。「DELETE SONG1.X21? (Y/N)」で確かめ、Y で消す（N か ESC でやめる。
; ほかのキーは受け付けない）。消したら一覧を読み直し、カーソルは同じ番号（最後のものを消したら1つ前）に置く
SEL_DEL:
        LD A,(SEL_AREA)
        OR A
        RET Z
        LD A,(SEL_NF)
        OR A
        RET Z
        CALL SEL_CURNAME
        LD HL,SEL_INFN
        LD DE,SEL_NAME
        CALL SEL_FMT
        LD A,'$'
        LD (DE),A
        CALL X_CRLF
        LD DE,SEL_MSG_DEL
        CALL X_PRSTR
        LD DE,SEL_NAME
        CALL X_PRSTR
        LD DE,SEL_MSG_YN
        CALL X_PRSTR
SEL_DEL_1:
        LD C,6
        LD E,0FFH
        CALL BDOS
        OR 20H              ; 小文字にそろえる（ESC は $3B になる）
        CP 'y'
        JR Z,SEL_DEL_2
        CP 'n'
        JP Z,X_MSGCLR
        CP 1BH+20H
        JR NZ,SEL_DEL_1
        JP X_MSGCLR
SEL_DEL_2:
        LD A,(SEL_DRV)      ; 開いているドライブとフォルダの、そのファイル
        LD (SEL_ODRV),A
        LD HL,(SEL_CLU)
        LD (SEL_OCLU),HL
        LD HL,SEL_INFN
        CALL SEL_FDEL
        CALL X_CRLF
        INC A
        JR NZ,SEL_DEL_3
        LD DE,SEL_MSG_FERR
        CALL X_PRSTR
        JP X_CRLF
SEL_DEL_3:
        LD A,(SEL_FI)
        PUSH AF
        CALL SEL_READ
        POP BC
        LD A,(SEL_NF)
        OR A
        JR Z,SEL_DEL_5      ; 曲がなくなれば、SEL_READ のとおりフォルダの列
        DEC A
        CP B
        JR C,SEL_DEL_4
        LD A,B
SEL_DEL_4:
        LD (SEL_FI),A
        LD A,1
        LD (SEL_AREA),A
SEL_DEL_5:
        LD DE,SEL_MSG_DELOK
        CALL X_PRSTR
        CALL X_CRLF
        JP SEL_DRAWLIST

; HL の名前11文字のファイルを、SEL_ODRV・SEL_OCLU のフォルダから消す（$13。A = 0：消せた、$FF：消せない）。
; LSX-Dodgers は、ファイル検索（$11・$12）で最後に見つかったもののドライブと名前を控え（SFILE）、開く・消す・作るときに
; FCB のドライブと名前が同じなら、ディレクトリを探さずに控えを使う（LDFILE.ASM の SOPENX）。消すときにそうなると、控えの
; 写しに消した印を付けるだけで、ディスクの名前は残り（クラスタは FAT から外す）、A = 0 で戻る（KILL）。一覧を読んだすぐあとに
; 最後のファイルを消せなかったのはこのため（実機）。控えは一度使うと消えるので、先に $0F で開いて（読むだけで
; 害がない）使わせてから消す
SEL_FDEL:
        PUSH HL
        CALL SEL_FCBNEW
        LD BC,11
        LDIR
        LD DE,SEL_FCB
        LD C,0FH
        CALL SEL_BDOS
        POP HL
        CALL SEL_FCBNEW
        LD BC,11
        LDIR
        LD DE,SEL_FCB
        LD C,13H
        JP SEL_BDOS

; ---- 文字列 ----
; キーの案内（25行目。24行目は空ける）
SEL_KEYS:       DB 4,1EH,1FH,1DH,1CH,':',7,'SELECT    ',4,'RETURN:',7,'OPEN    ',4,'D:',7,'DRIVE    '
                DB 4,'DEL:',7,'DELETE    ',6,'ESC:',7,'BACK',0
SEL_KEYSV:      DB 4,1EH,1FH,1DH,1CH,':',7,'SELECT    ',4,'RETURN:',7,'OPEN    ',4,'D:',7,'DRIVE    ',4
SEL_KEYSV_K:    DB 'W:',7,'SAVE HERE    ',6,'ESC:',7,'BACK',0
SEL_MSG_SVSONG: DB 'SAVE SONG(X21 FILE)$'
SEL_MSG_SVPCM:  DB 'SAVE PCM(P21 FILE)$'
SEL_MSG_RET:    DB 'RETURN:$'
SEL_MSG_OPEN:   DB 'OPEN$'
SEL_MSG_DRIVE:  DB 'DRIVE $'
SEL_MSG_COLON:  DB ':  $'
SEL_MSG_DOTS:   DB '...$'
SEL_MSG_DIR:    DB '<DIR>$'
SEL_MSG_X21:    DB '.X21$'
SEL_MSG_LDSONG: DB 'LOADING SONG...$'
SEL_MSG_NOTX21: DB 'NOT X21 FILE$'
SEL_MSG_FERR:   DB 'FILE ERROR$'
SEL_MSG_LDPCM:  DB 'LOADING PCM$'
SEL_MSG_NOP21:  DB 'P21 NOT FOUND$'
SEL_MSG_NOTNDX: DB 'NOT P21 FILE$'
SEL_MAGIC21:    DB 'P21F'
SEL_MSG_LOADOK: DB 'LOAD OK$'
SEL_MAGICP:     DB 'X21P'
SEL_MSG_LONG:   DB 'PATH TOO LONG$'
SEL_MSG_BYTES:  DB ' BYTES$'
SEL_MSG_DEL:    DB 'DELETE $'
SEL_MSG_YN:     DB '? (Y/N)$'
SEL_MSG_DELOK:  DB 'DELETE OK$'
SEL_EXTS:                   ; 一覧に出すファイルの拡張子（種類 0・1 の順。SEL_ENT_F・SEL_PREXT）
SEL_EXT:        DB 'X21'
SEL_P21E:       DB 'P21'

; ---- 作業領域 ----
SEL_SAVE:   DB 0            ; 保存先を選ぶ間（1：W の .X21、2：U の .P21）。0：ふつうの選曲画面
SEL_INIT:   DB 0            ; 1：一度開いた（次からは最後に開いていたフォルダ）
SEL_DRV:    DB 0            ; 開いているドライブ（A：0 〜 H：7）
SEL_TRY:    DB 0            ; D で調べているドライブ
SEL_CUR:    DB 0            ; LSX-Dodgers のカレントドライブ（初めて開いたときに控える）
SEL_CLU:    DW 0            ; 開いているフォルダのクラスタ番号（0：ルート）
SEL_PLEN:   DB 1            ; パスの長さ
SEL_ND:     DB 0            ; フォルダの数
SEL_NF:     DB 0            ; 曲の数
SEL_AREA:   DB 0            ; カーソルのある列（0：フォルダ、1：曲）
SEL_DI:     DB 0            ; フォルダのカーソルの番号
SEL_FI:     DB 0            ; 曲のカーソルの番号
SEL_PGS:    DW 0            ; 書いてあるページ（下位：フォルダ、上位：曲）
SEL_NAME:   DS 13           ; 「NAME.EXT」
SEL_LNAME:  DW 0            ; 読んでいる曲の名前の場所
SEL_FOFS:   DS 3            ; 読んでいるファイルの今の位置
SEL_REM:    DS 3            ; 読む残り
SEL_CRC:    DW 0
SEL_SLOT:   DB 0            ; NDX を読んでいるスロット
SEL_QUIET:  DB 0            ; 1：.P21 が見つからなくても何も言わない（曲と同じ名前の .P21 を探すとき）
SEL_P21H:   DS 16           ; 読んでいる .P21 の先頭16バイト
SEL_PEND:   DS 3            ; 読んでいる部分の終わりの位置
SEL_SNAME:  DS 8            ; 読んでいる曲の名前
SEL_SDRV:   DB 0            ; 読んでいる曲のドライブとフォルダ
SEL_SCLU:   DW 0
SEL_ODRV:   DB 0            ; 開くファイルのドライブとフォルダ
SEL_OCLU:   DW 0
SEL_TMPN:   DS 11           ; 読む .P21 の名前と拡張子
SEL_PCHAR:  DB '1'          ; '1'：PCM1、'2'：PCM2
SEL_WLEN:   DS 3            ; そのスロットの長さ
SEL_WCRC:   DW 0            ; そのスロットのチェックサム
SEL_WNOTE:  DB 0            ; そのスロットのノート番号
SEL_EADR:   DS 3            ; EMM・GRAM に書く位置
SEL_FILLH:  DB 0
SEL_P2RT:   DS 2+X_P2SLOTS*2 ; 開いた N2X の周波数・スロットの数・置き場所の表（X_P2RT と同じ並び）
SEL_P2E:    DW 0
SEL_INFN:   DS 11           ; カーソルのある曲の名前と拡張子（23行目と DEL）
SEL_NUM:    DS 4            ; 23行目に書く大きさ            ; PCM2 の表の、読んでいるスロットの場所
