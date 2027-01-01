; JINGLE.ASM - 起動したときのジングル
;
; X1 の電源を入れたあと、最初に PCM を鳴らしたとき、DAC が $00 のあたりから $80 のあたりへ跳んで「ブツ」と鳴る。静かな曲の
; 途中で初めて PCM が鳴ると、とても目立つ。そこで、起動したときに画面の真ん中に題名を出して短い曲を鳴らし、その中で済ませる。
; 曲は FM と SSG だけで小さく始まり、だんだん大きくなって、最後の和音で初めて PCM（太鼓）が鳴る。「ブツ」はその和音に隠れる。
; 約4秒。どれかのキーで飛ばせる（太鼓より前に飛ばしたときは、その場で DAC を $80 にして済ませる）。
;
; 曲は jingle フォルダの JINGLE.X21（X21MAKER で変換したもの。ループなし、本体は 3.5KB まで。圧縮していてもよいが、展開の分だけ
; 鳴り始めるのが遅れる）、PCM は JINGLE.P21（PCM1 だけを使う。2ch目を使うと $1FD0 に書いて画面の表示モードに触るため）。
; 元の MIDI なども同じフォルダにある。曲の準備と演奏は、PC から受け取ったときと同じ処理を使う。
;
; 低い番地の部分のいちばん後ろに置き、鳴らし終わったあとは、同じ場所を選曲画面などの作業領域に使う（X21PLAY.ASM の終わり）。
; X_START が、ほかの用意をする前に1回だけ呼ぶ。SIO には触らない（RTS は下がったままなので、その間 PC は送るのを待つ）

JG_BANK     EQU 8           ; 高い番地の部分を控えておくバンク（曲は先頭のバンク、圧縮した写しは最後のバンクに入る）
JG_ROW      EQU 12          ; 題名の場所（80桁×25行の真ん中）
JG_COL      EQU 34
JG_STAGES   EQU 8           ; 作る PCM の音量の段の数（ベロシティ 81 以上で使える。22段全部だと約0.35秒かかるため）

JG_RUN:
        ; 高い番地の部分を、変数も、自分で書き換える命令も、そのまま控える。終わったら戻して、起動した直後の状態から始める
        LD A,JG_BANK
        LD HL,8000H
        LD DE,0
        LD BC,X_END-8000H
        CALL ENG_XCOPY
        LD A,0C9H           ; 曲の準備と演奏の処理が、メッセージと演奏の状態を画面に書かないように、RET にしておく
        LD (X_PRCHR),A
        LD (X_PRSTATE),A
        CALL X_INIT1
        CALL X_INIT2
        LD D,24             ; 25行目は LSX-Dodgers が消さない（プログラムの更新で起動し直したときは、前の画面が残っている）
        CALL SCR_CLRROW
        CALL X_INIT3
        CALL JG_PCMSET
        CALL JG_SONGSET
        JR C,JG_END
        LD A,JG_STAGES
        LD (PCM_TBL_N+1),A
        CALL PCM_TBLINIT
        LD DE,JG_ROW*256+JG_COL     ; 用意ができてから題名を出す（出るのと鳴るのがほぼ同時になる）
        CALL SCR_AT
        LD DE,JG_TITLE
        CALL SCR_STR
JG_RUN_1:
        LD C,6              ; 起動する前に押されたキーは捨てる
        LD E,0FFH
        CALL BDOS
        OR A
        JR NZ,JG_RUN_1
        CALL X_PLAY
JG_WAIT:
        LD A,(ENG_CLOCK)    ; 曲が終わるまで待つ。約50ms ごとにキーを見て、押されていたら飛ばす（X_IDLE と同じ間隔）
        ADD A,10
        LD B,A
JG_WAIT_1:
        LD A,(ENG_EVENT)
        OR A
        JR NZ,JG_END
        LD A,(ENG_CLOCK)
        SUB B
        JP M,JG_WAIT_1
        LD C,6
        LD E,0FFH
        CALL BDOS
        OR A
        JR Z,JG_WAIT
JG_END:
        CALL X_HALT         ; FM はキーオフするだけなので、余韻は自然に消える
JG_END_1:
        LD A,(PX_RATE)      ; PCM を途中で止めたときは、DAC が中央（$80）に戻って止まるまで待つ
        INC A
        JR NZ,JG_END_1
        LD BC,IO_LPT        ; PCM が鳴る前に飛ばしたときは、ここで DAC を中央（$80）にする（鳴ったあとなら、もう $80 なので変わらない）
        LD A,80H
        OUT (C),A
        DI
        CALL X_INTOFF
        LD A,JG_BANK        ; 控えを戻す（ENG_XCOPY は自分の上にも同じ命令を写す）
        LD HL,0
        LD DE,8000H
        LD BC,X_END-8000H
        CALL ENG_XCOPY
        EI
        RET

; PCM を EMM に置いて、PC から受け取ったときと同じように登録する（JINGLE.P21 の PCM1 の部分。.N1X と同じ形）
JG_PCMSET:
        LD IX,JG_N1X
        LD A,(IX+5)         ; 周波数の番号
        LD (ENG_PCMRATE),A
        LD A,(IX+6)         ; スロットの数
        LD (ENG_PCMMAX),A
        LD C,A
        LD B,0
        LD L,A              ; 表（6バイトずつ）とチェックサム（2バイトずつ）の後ろに、ノート番号（1バイトずつ）、波形と続く
        LD H,B
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD DE,JG_N1X+16
        ADD HL,DE
        LD DE,PCM_NOTE
        LDIR
        PUSH HL
        CALL ENG_PCMTBL
        POP HL              ; HL = 波形
        LD IX,JG_N1X+16     ; IX = 表（EMM の番地3バイト、長さ3バイト）
        LD DE,PCM_LEN
        LD BC,PCM_VALID     ; C = スロット（PCM_VALID は 256 の倍数の番地）
JG_PCM_1:
        LD A,(IX+3)         ; 長さの上位は 0（全部で 32KB より短い）。PCM_LEN は X_INIT1 が消してある
        LD (DE),A
        INC DE
        LD A,(IX+4)
        LD (DE),A
        INC DE
        INC DE
        OR (IX+3)
        JR Z,JG_PCM_3       ; 登録していないスロット
        LD A,1
        LD (BC),A
        PUSH BC
        PUSH DE
        PUSH HL
        LD L,(IX+0)
        LD H,(IX+1)
        LD E,(IX+2)
        CALL EMM_SETADR
        POP HL
        LD E,(IX+3)
        LD D,(IX+4)
        LD BC,IO_EMM_D
JG_PCM_2:
        LD A,(HL)
        OUT (C),A
        INC HL
        DEC DE
        LD A,D
        OR E
        JR NZ,JG_PCM_2
        POP DE
        POP BC
JG_PCM_3:
        PUSH BC
        LD BC,6
        ADD IX,BC
        POP BC
        INC C
        LD A,(ENG_PCMMAX)
        CP C
        JR NZ,JG_PCM_1
        JP X_N2SBUILD

; 曲をバンクRAM に置いて、演奏できるようにする（PC から受け取ったときの X_RX_SONG と同じ順）。おかしければ CY = 1
JG_SONGSET:
        LD HL,JG_SONG
        LD DE,X_HDR
        LD BC,64
        LDIR
        LD HL,JG_SONGLEN    ; 上位は 0（起動したときのまま）
        LD (X_LEN),HL
        CALL X_CHKHDR
        RET C
        LD HL,JG_SONG+64    ; ここは窓の中なので、バンクRAM へ直接は写せない。展開用のバッファを通す
        LD DE,ZX_BUF
        LD BC,JG_SONGLEN-64
        PUSH BC
        LDIR
        LD HL,(X_DST)       ; 置く場所（圧縮なしは 512KB の先頭、圧縮ありは終わり。どちらもバンクの境目はまたがない）
        LD A,(X_DST+2)
        CALL ENG_POS
        EX DE,HL
        LD HL,ZX_BUF
        POP BC
        CALL ENG_XCOPY
        JP X_SONGSET

JG_TITLE:   DB 'X 2 1 m u s$'

JG_SONG:
        INCBIN "jingle/JINGLE.X21"
JG_SONGLEN  EQU $-JG_SONG
        IF JG_SONGLEN-64 > 0E00H
        ERROR "JINGLE.X21 is too long (max 3584 bytes + header)"
        ENDIF
JG_P21:
        INCBIN "jingle/JINGLE.P21"
JG_N1X      EQU JG_P21+16   ; PCM1 の部分（先頭16バイトは .P21 の印と長さ）
