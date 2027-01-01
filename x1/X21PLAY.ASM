; X21PLAY.ASM - X1 側の本体（$8000 に置く）
;
; 演奏画面（テキストVRAM に直接書く。SCREEN.ASM）とキー（KEY.ASM）。
;   PC から曲データ（種類1）と PCM（種類2・4）を受け取り、曲データは圧縮されていれば展開する
;   SPACE : 演奏開始／停止（停止すると開始位置に戻る。一時停止中は再開）
;   P     : 一時停止／再開
;   O     : フェードアウト
;   ← → : 5秒戻る／10秒進む
;   Z     : PCM1／PCM2 の選択（選んでいる方に◆）
;   ↑ ↓ : 選んでいる PCM の一覧のページ
;   1〜8・A〜H : FM のミュート、I〜K：SSG のミュート、9：PCM1 のミュート、0：PCM2 のミュート、V：反転、X：解除
;   Y     : 通信速度（62500 ⇔ 125000）
;   TAB   : 25行目のキーの案内を、4つの形で順に切り替える
;   S     : 選曲画面へ（SELECT.ASM。ESC で戻る）、W：曲を保存、U：PCM を保存（SAVE.ASM）
;   Q     : 画面の書き直しを止める／再開する（右上の負荷の表示だけは書き直す。開発用）
;   T     : PCM TEST（入るときに演奏を止める。0〜7 で、選んでいる PCM の表示中のページの PCM を鳴らす）
;   ESC   : 終了（EXIT? (Y/N) で確かめる）
;
; アセンブル：build.bat（PASMO で X21PLAY.BIN を作り、X21PLAY_L.ASM がつなげて X21PLAY.COM にする）

        ORG 8000H

; 256の倍数の番地に置く表など（$8000 からのプログラムは音量の段の表（PCM.ASM の PCM_PROGEND、$AC00）より前で終わること）
; 音量の段の表（22ページ）：$AC00〜$B1FF、$B200〜$BFFF（展開用のバッファと同じ場所）、$C200〜$C2FF、$CD00〜$CDFF（PCM.ASM の PCM_TPAGE）。
; X1 側の PCM の名前は、表の場所にするためになくした
ZX_BUF      EQU 0B200H      ; 展開のときに圧縮データを写すバッファ（$BFFF まで。使ったら PCM_TDIRTY を立てる）
PX2_TBL     EQU 0C400H      ; 2ch目の PCM の表（64×6。GRAM の番地、バンク、ティック数、使える）
CP_VALID    EQU 0C000H      ; 位置合わせの印ごとの「残した」（256）
ENG_ISRSTK  EQU 0C200H      ; ティック割込み専用のスタック（$C100〜$C1FF）
ENG_RFLAG   EQU 0C300H      ; レジスタごとの印（256）
CRC_TBL     EQU 0C600H      ; CRC の表（512バイト）
SH_OPM1     EQU 0C800H      ; OPM#1 の影（256）
SH_OPM2     EQU 0C900H      ; OPM#2 の影（256）
SH_PSG      EQU 0CA00H      ; PSG の影（16）
PCM_NOTE    EQU 0CA40H      ; PCM1 のスロットごとのノート番号（64。U で .N1X に書くため）
P2_NOTE     EQU 0CA80H      ; PCM2 のスロットごとのノート番号（24）
X_P2LENS    EQU 0CAA0H      ; PCM2 のスロットごとの長さ（24×2。未登録は 0）。続けてチェックサムを置く（X_P2CLR が
                            ; 一緒に消す）
X_P2CRCS    EQU 0CAD0H      ; PCM2 のスロットごとのチェックサム（24×2。HDD から N2X を読むとき、同じなら読まない。$CAFF まで）
PCM_VALID   EQU 0CB00H      ; スロットごとの「受け取り済み」（64）。続けて PCM_ADRT（128）
PCM_LEN     EQU 0CBC0H      ; スロットごとの長さ（64×3）
X_WORK      EQU 0CB00H      ; 起動時に 0 にする範囲
X_HDR       EQU 0C580H      ; 受け取り中の曲データの先頭部分（64。.X21）
PCM_CRC     EQU 0CC80H      ; PCM1 のスロットごとのチェックサム（64×2。HDD から NDX を読むとき、同じなら読まない）
X_WORKEND   EQU 0CD00H
X_STACK     EQU 0D100H      ; スタック（$CE80〜$D0FF）

        JP X_START

        INCLUDE "X1IO.ASM"
        INCLUDE "PCM.ASM"
        INCLUDE "PCMX.ASM"
        INCLUDE "ENGINE.ASM"
        INCLUDE "FADE.ASM"
        INCLUDE "ZX0.ASM"
        INCLUDE "EMM.ASM"
        INCLUDE "CRC.ASM"
        INCLUDE "SIO.ASM"

; ---- 起動の用意（3つに分けてある。ジングル（JINGLE.ASM）も使う）----
; 1：作業領域と音源の影を消し、LSX-Dodgers の画面を消しておく（カーソルを左上に）
X_INIT1:
        LD HL,X_WORK
        LD DE,X_WORK+1
        LD BC,X_WORKEND-X_WORK-1
        LD (HL),0
        LDIR
        CALL ENG_RESET
        CALL ENG_INITFLAG
        CALL X_NOTE1INIT
        CALL X_NOTE2INIT
        LD A,1
        LD (X_NEWMSG),A
        LD A,0FFH
        LD (ENG_PCMNOW),A
        LD (ENG_PCM2NOW),A
        LD E,0CH
        LD C,2
        JP BDOS
; 2：割込みを止めて、CTC の割込みベクタを替え、PCM と画面の用意をする（割込みは止めたまま戻る）
X_INIT2:
        DI
        LD HL,(VEC_CTC0)
        LD (X_SAVE0),HL
        LD HL,(VEC_CTC3)
        LD (X_SAVE3),HL
        LD HL,PX_ISR1
        LD (VEC_CTC0),HL
        LD HL,ENG_TICK
        LD (VEC_CTC3),HL
        CALL PX_STOPALL
        CALL PX_READGB      ; 画面の表示モード（$1FD0）を控える
        CALL PX_HIDEGRAM    ; 2ch目の PCM を置く GRAM を、画面に映らないようにする
        JP SCR_PALON        ; 文字の色を X21PLAY の色にする
; 3：CTC を動かして、割込みを許す
X_INIT3:
        LD BC,IO_CTC2       ; 負荷の表示の時計：割込みなし、タイマ、プリスケーラ256、定数 256（64μs ごとに減る）
        LD A,27H
        OUT (C),A
        XOR A
        OUT (C),A
        IN A,(C)            ; 最初のティック割込みで比べる値
        LD (ENG_CTCLAST),A
        LD BC,IO_CTC3
        LD A,0A7H           ; 割込みあり、タイマ、プリスケーラ256、定数が続く
        OUT (C),A
        LD A,78             ; 4MHz ÷ 256 ÷ 78 ≒ 200.32Hz
        OUT (C),A
        CALL ENG_WINMAIN
        EI
        RET
; 割込みを止めて呼ぶ。CTC ch3・ch2 を止めて、CTC の割込みベクタを元に戻す（終わるとき・プログラムを入れ替えるとき・ジングルのあと）
X_INTOFF:
        LD BC,IO_CTC3
        LD A,03H
        OUT (C),A
        DEC C
        OUT (C),A
        LD HL,(X_SAVE0)
        LD (VEC_CTC0),HL
        LD HL,(X_SAVE3)
        LD (VEC_CTC3),HL
        RET

X_START:
        LD SP,X_STACK
        CALL JG_RUN         ; 起動したときのジングル（JINGLE.ASM）。終わると、高い番地の部分は起動した直後の状態に戻っている
        CALL X_INIT1
        CALL SCR_FRAME
        CALL CRC_INIT
        CALL X_INIT2
        CALL X_P2CLR        ; 2ch目の PCM は、まだ受け取っていない
        LD A,(X_SIODIV)
        CALL SIO_INIT
        CALL X_INIT3
        LD DE,X_MSG_HELP
        CALL X_PRSTR
        CALL X_CRLF

; ---- 待機：約50ms ずつ受信を見て、その合間にキーを見る（キーを見る間は RTS を下げる）----
X_IDLE:
        XOR A               ; 受け取りは終わった（ティック割込みをふだんの形に戻す）
        LD (ENG_RXING),A
        CALL SIO_RTS_ON
        LD A,(SIO_PCNT)     ; RTS を下げたあとに届いて、置き場にたまっている（次の受信の頭）
        OR A
        JP NZ,X_RECV
        ; ティックの変わり目から数え始める（途中から数えると、待つ長さが 9〜10 ティックでばらつき、IDLE が揺れる）
        LD A,(ENG_CLOCK)
        LD E,A
X_IDLE_W:
        LD BC,IO_SIO_AC
        IN A,(C)
        RRCA
        JP C,X_RECV
        LD A,(ENG_CLOCK)
        CP E
        JR Z,X_IDLE_W
        LD HL,(ENG_CLOCK)
        LD (X_LIMIT),HL     ; 待ち始めた時刻
        LD HL,0
        LD (X_SPIN),HL
X_IDLE_1:
        LD HL,(X_SPIN)      ; 負荷の表示：待つ間に回った回数（割込みに取られた時間が多いほど少ない）
        INC HL
        LD (X_SPIN),HL
        LD BC,IO_SIO_AC
        IN A,(C)
        RRCA
        JP C,X_RECV
        ; 10ティック以上たったか（「ちょうど10」で比べると、割込みが長く続いて時刻が飛んだときに抜けられなくなる）
        LD HL,(ENG_CLOCK)
        LD DE,(X_LIMIT)
        OR A
        SBC HL,DE
        LD DE,10
        OR A
        SBC HL,DE
        JR C,X_IDLE_1
        CALL SIO_RTS_OFF
        LD HL,(X_SPIN)      ; いちばん多く回ったとき（止まっているとき）を 100% とする
        LD DE,(X_SPINMAX)
        OR A
        SBC HL,DE
        JR C,X_IDLE_0
        LD HL,(X_SPIN)
        LD (X_SPINMAX),HL
X_IDLE_0:
        LD A,(X_SEL)        ; 選曲画面では、演奏画面の書き直しはしない（右上の負荷の表示だけ）
        OR A
        JR Z,X_IDLE_0A
        CALL SCR_LOAD
        JR X_IDLE_3
X_IDLE_0A:
        LD A,(X_INFO)       ; 受け取ったあとなどに、キーの案内とファイル名を書き直す
        OR A
        JR Z,X_IDLE_0B
        XOR A
        LD (X_INFO),A
        CALL SCR_INFO
        CALL SCR_PCMLIST
X_IDLE_0B:
        CALL SCR_LOAD
        ; 画面の書き直しは、演奏中と PCM TEST 中だけ毎回。止まっている間は、キーや受信で何か変わったときだけ1回
        ; （書き直しのたびに、本体の YM2151 の出力にヘリコプターの羽のような雑音が乗るため）
        LD A,(X_NOSCR)
        OR A
        JR NZ,X_IDLE_3
        LD A,(X_MODE)
        DEC A               ; 1：演奏中
        JR Z,X_IDLE_U
        LD A,(X_TEST)
        OR A
        JR NZ,X_IDLE_U
        LD HL,X_DIRTY
        OR (HL)
        JR Z,X_IDLE_3
X_IDLE_U:
        XOR A
        LD (X_DIRTY),A
        CALL SCR_UPDATE
X_IDLE_3:
        LD A,(ENG_EVENT)
        OR A
        JR Z,X_IDLE_2
        XOR A               ; ループしない曲が終わった
        LD (ENG_EVENT),A
        LD (X_MODE),A
        INC A
        LD (X_DIRTY),A
        LD DE,X_MSG_END
        CALL X_PRSTATE
X_IDLE_2:
        LD A,(ENG_FDON)     ; フェードアウトが終わった：止めて開始位置に戻る
        CP 2
        JR NZ,X_IDLE_4
        LD (X_DIRTY),A
        CALL X_STOP
X_IDLE_4:
        LD C,6
        LD E,0FFH
        CALL BDOS
        OR A
        JP Z,X_IDLE
        CALL X_KEY
        LD A,1
        LD (X_DIRTY),A
        JP X_IDLE

; （キーの処理と、演奏・停止・早送り・巻き戻しは KEY.ASM）

; ミュート
X_K_FM:                     ; A＝ch（0〜15）
        LD B,A
        LD HL,1
        OR A
        JR Z,X_K_FM_2
X_K_FM_1:
        ADD HL,HL
        DJNZ X_K_FM_1
X_K_FM_2:
        LD DE,(ENG_MUTEFM)
        LD A,E
        XOR L
        LD L,A
        LD A,D
        XOR H
        LD H,A
        LD (ENG_MUTEFM),HL
        JR X_MUTED
X_K_SSG:
        SUB 'I'
        LD B,A
        LD A,1
        JR Z,X_K_SSG_2
X_K_SSG_1:
        ADD A,A
        DJNZ X_K_SSG_1
X_K_SSG_2:
        LD HL,ENG_MUTESSG
        XOR (HL)
        LD (HL),A
        JR X_MUTED
X_K_PCM:
        LD HL,ENG_MUTEPCM
X_K_PCM_1:
        LD A,(HL)
        XOR 1
        LD (HL),A
        JR X_MUTED
X_K_PCM2:                   ; 2ch目の PCM
        LD HL,ENG_MUTEPCM2
        JR X_K_PCM_1
X_K_INV:
        LD HL,(ENG_MUTEFM)
        LD A,H
        CPL
        LD H,A
        LD A,L
        CPL
        LD L,A
        LD (ENG_MUTEFM),HL
        LD HL,ENG_MUTESSG
        LD A,(HL)
        XOR 7
        LD (HL),A
        LD HL,ENG_MUTEPCM2
        LD A,(HL)
        XOR 1
        LD (HL),A
        JR X_K_PCM
X_K_CLR:
        LD HL,0
        LD (ENG_MUTEFM),HL
        XOR A
        LD (ENG_MUTESSG),A
        LD (ENG_MUTEPCM),A
        LD (ENG_MUTEPCM2),A
X_MUTED:
        JP ENG_MUTEAPPLY    ; 色はメインループの画面の書き直しで変わる

; 9：画面の書き直しを止める／再開する（負荷の表示で、画面の書き直しが演奏に響いているかを確かめるため。開発用）
X_K_NOSCR:
        LD A,(X_NOSCR)
        XOR 1
        LD (X_NOSCR),A
        LD DE,X_MSG_SCRON
        JR Z,X_K_NOSCR_1
        LD DE,X_MSG_SCROFF
X_K_NOSCR_1:
        JP X_PRSTR

; Y：通信速度の切り替え（62500 ⇔ 125000。標準は 62500、125000 は任意）
X_K_SPEED:
        LD A,(X_SIODIV)
        XOR 3               ; 2 ⇔ 1
        LD (X_SIODIV),A
        DI
        CALL SIO_INIT
        EI
X_PRBAUD:
        LD DE,X_MSG_B62
        LD A,(X_SIODIV)
        CP 2
        JR Z,X_PRBAUD_1
        LD DE,X_MSG_B125
X_PRBAUD_1:
        JP X_PRSTR

; TAB：25行目のキーの案内を、4つの形で順に切り替える
X_K_TAB:
        LD A,(X_GUIDE)
        INC A
        AND 3
        LD (X_GUIDE),A
        JP SCR_KEYS

; T：PCM TEST に入る／抜ける。入るときは、演奏中・一時停止中なら停止して開始位置に戻る（抜けても止まったまま）
X_K_TEST:
        LD A,(X_TEST)
        XOR 1
        LD (X_TEST),A
        JR Z,X_K_TEST_1
        LD A,(X_MODE)
        OR A
        CALL NZ,X_STOP
X_K_TEST_1:
        JP SCR_KEYS         ; 24・25行目の案内を入れ替える

; 試聴：選んでいる PCM の、表示中のページの A 番目（0〜7）を、長さの分だけ元の音量で鳴らす（2ch とも止めてから）
X_K_TESTPLAY:
        PUSH AF
        CALL PCM_TBLINIT    ; 音量の段の表（試聴は段0）
        POP AF
        LD C,A
        LD A,(X_PSEL)
        LD (SCR_PCH),A
        CALL SCR_SLOT
        LD (X_TSLOT),A
        LD B,A
        LD A,(X_PSEL)
        OR A
        JP NZ,X_K_TESTPLAY2
        LD L,B
        LD H,PCM_VALID/256  ; 受け取っていないスロット（最大個数より後ろを含む）は 0
        LD A,(HL)
        OR A
        RET Z
        LD A,(ENG_PCMRATE)  ; 長さの分のティック数
        LD C,A
        LD A,(X_TSLOT)
        CALL ENG_P1TICKS
        PUSH HL
        LD A,(X_TSLOT)      ; EMM のアドレス
        ADD A,A
        ADD A,40H           ; PCM_ADRT の下位
        LD L,A
        LD H,PCM_VALID/256
        LD A,(HL)
        INC L
        LD E,(HL)
        LD H,A
        LD L,0
        DI
        CALL ENG_PCMSTOPALL
        LD A,(ENG_PCMRATE)
        LD C,0              ; 試聴は元の音量
        CALL PX_START1
        POP HL
        LD (ENG_TLEFT),HL
        LD HL,ENG_SKNEW
        SET 0,(HL)
        LD A,(X_TSLOT)
        LD (ENG_TSLOT),A
        LD (ENG_PCMNOW),A
        EI
        RET
; PCM2：GRAM から、表のティック数の分だけ鳴らす
X_K_TESTPLAY2:
        LD A,B
        CALL PX2_ENT
        PUSH HL
        LD DE,5
        ADD HL,DE
        LD A,(HL)
        POP HL
        OR A
        RET Z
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
        DI
        CALL ENG_PCMSTOPALL
        LD A,(PX2_RATE)
        LD C,0              ; 試聴は元の音量
        CALL PX_START2
        POP HL
        LD (ENG_TLEFT2),HL
        LD HL,ENG_SKNEW
        SET 1,(HL)
        LD A,(X_TSLOT)
        LD (ENG_TSLOT2),A
        LD (ENG_PCM2NOW),A
        EI
        RET

; E:H:L ÷ C → E:H:L、A = 余り（B を壊す）
X_DIV8:
        XOR A
        LD B,24
X_DIV8_1:
        ADD HL,HL
        RL E
        RLA
        CP C
        JR C,X_DIV8_2
        SUB C
        INC L
X_DIV8_2:
        DJNZ X_DIV8_1
        RET

; ↑ ↓：選んでいる PCM の一覧のページ
X_K_PGUP:
        CALL X_PGSEL
        LD A,(HL)
        OR A
        RET Z
        DEC (HL)
        JP SCR_PCMLIST
X_K_PGDN:
        CALL X_PGSEL
        CALL SCR_PAGES
        LD B,A
        LD A,(HL)
        INC A
        CP B
        RET NC
        LD (HL),A
        JP SCR_PCMLIST
; 選んでいる PCM のページの場所 → HL（SCR_PCH も選んでいる方にする）
X_PGSEL:
        LD A,(X_PSEL)
        LD (SCR_PCH),A
        JP SCR_PGPTR

; Z：PCM1／PCM2 の選択（◆を付け替える）
X_K_PSEL:
        LD A,(X_PSEL)
        XOR 1
        LD (X_PSEL),A
        JP SCR_PCMLIST

; ESC：確認してから終了（Y で終わる。N か ESC でやめる。ほかのキーは受け付けない）
X_K_ESC:
        CALL X_CRLF         ; 前のメッセージ（改行なしで終わるものもある）の続きに書かない
        LD DE,X_MSG_EXIT
        CALL X_PRSTR
X_K_ESC_1:
        LD C,6
        LD E,0FFH
        CALL BDOS
        OR 20H              ; 小文字にそろえる（ESC は $3B になる）
        CP 'y'
        JR Z,X_EXIT
        CP 'n'
        JR Z,X_MSGCLR
        CP 1BH+20H
        JR NZ,X_K_ESC_1
; 21行目のメッセージを消す（やめたことが分かるように）
X_MSGCLR:
        CALL X_CRLF
        LD A,' '            ; 改行の後の1文字目で、行を消してから書く
        CALL X_PRCHR
        JP X_CRLF

X_EXIT:
        DI
        XOR A
        LD (ENG_STATE),A
        CALL ENG_SILENCE
        CALL SCR_PALOFF
        CALL X_INTOFF
        CALL SIO_LSXINIT
        CALL ENG_WINMAIN
        EI
        CALL PX_CLRGRAM     ; PCM2 の波形を消してから GRAM を見せる（波形の $80 が白い縦の縞に見えるため）
        CALL PX_SHOWGRAM
        CALL SCR_CLS        ; 25行目は LSX-Dodgers が消さない（24行で使っている）ので、ここで全部消す
        LD E,0CH            ; 画面を消して LSX-Dodgers に戻る
        LD C,2
        CALL BDOS
        LD C,0
        JP BDOS

; ---- 受信 ----
X_RECV:
        LD A,1              ; 受け取っている間、ティック割込みは時刻だけ進める（ENGINE.ASM の ENG_TICK）
        LD (ENG_RXING),A
        LD (PCM_TDIRTY),A   ; 受け取りは展開用のバッファを使うので、次に鳴らす前に音量の段の表を作り直す
        LD A,(X_SEL)        ; 選曲画面なら、演奏画面に戻ってから受け取る（その間は PC に待ってもらう）
        OR A
        JR Z,X_RECV_S
        CALL SIO_RTS_OFF
        XOR A
        LD (X_SEL),A
        LD (SEL_SAVE),A
        CALL SCR_FRAME
        LD A,(X_MODE)       ; 演奏中なら、下で止めてから RTS を戻す（ここで戻すと、止める間に届いたバイトがあふれる）
        OR A
        CALL Z,SIO_RTS_ON
X_RECV_S:
        LD A,1              ; 受信のあとで画面を1回書き直す（キーの案内とファイル名、PCM の一覧も）
        LD (X_DIRTY),A
        LD (X_INFO),A
        LD A,(X_MODE)       ; 演奏中なら止める（その間は PC に待ってもらう）
        OR A
        JR Z,X_RECV_0
        CALL SIO_RTS_OFF
        CALL X_HALT
        XOR A
        LD (X_MODE),A
        CALL SIO_RTS_ON
X_RECV_0:
        CALL SIO_ERRRST
        ; 始まりの印 X21T を探す（ほかのバイトは読み捨てる）
        LD D,0
X_RECV_1:
        CALL SIO_GETB
        JP C,X_RX_GONE
        LD E,A
        LD HL,X_MAGIC_T
        LD A,L
        ADD A,D
        LD L,A
        JR NC,X_RECV_2
        INC H
X_RECV_2:
        LD A,E
        CP (HL)
        JR Z,X_RECV_3
        LD D,0
        CP 'X'
        JR NZ,X_RECV_1
        INC D
        JR X_RECV_1
X_RECV_3:
        INC D
        LD A,D
        CP 4
        JR NZ,X_RECV_1
        ; 種類と長さ
        LD HL,0FFFFH
        LD DE,X_TYPE
        LD A,4
        CALL X_GETN
        JP C,X_RX_TO
        LD A,(X_TYPE)
        CP 1
        JR Z,X_RX_SONG
        CP 2
        JP Z,X_RX_PCM
        CP 3
        JP Z,X_RX_PROG
        CP 4
        JP Z,X_RX_PCM2
        CP 5
        JP Z,X_RX_FILE
        CP 6
        JP Z,X_RX_PNAME
        CP 7
        JP Z,X_RX_PCLR
        LD DE,X_MSG_BADTYPE
        JP X_RX_DRAIN

; 曲データ：先頭部分を確かめ、本体をバンクRAM に受け取る
X_RX_SONG:
        XOR A               ; 受け取り始めたら、前の曲は使えない
        LD (X_SONGOK),A
        LD (ENG_STATE),A
        LD DE,X_MSG_RXSONG
        CALL X_RXMSG
        LD DE,X_HDR
        LD A,64
        CALL X_GETN
        JP C,X_RX_TO
        CALL SIO_RTS_OFF    ; 先頭部分を確かめる間は、PC に待ってもらう（届いた分は置き場にためる。SIO.ASM）
        PUSH HL
        CALL X_CHKHDR
        POP HL
        LD DE,X_MSG_BADHDR
        JP C,X_RX_DRAIN
        PUSH HL
        LD HL,(X_DST)
        LD A,(X_DST+2)
        CALL ENG_POS
        LD (X_RBANK),A
        LD (X_RPTR),HL
        POP HL
        CALL SIO_RTS_ON
        LD DE,(X_HDR+21)
        LD A,(X_HDR+23)
        CALL X_RECVBANK
        JP C,X_RX_TO
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        CALL SIO_RTS_OFF    ; 展開と表示の間は PC に待ってもらう（X_IDLE で戻す）
        ; PC から受け取った曲。名前は先頭部分の #FILENAME
        LD HL,X_HDR+43
        LD DE,X_FNAME
        LD BC,8
        LDIR
        CALL X_SONGSET
        JP C,X_RX_EXPNG
        JP X_IDLE

; 本体をバンクRAM に置いたあとの共通の処理（PC から受け取ったとき、HDD から読んだとき）。
; 展開に失敗したら CY = 1。どちらも開始位置（CC110）で待つ（HDD から読んだ曲も）
X_SONGSET:
        LD HL,X_HDR
        LD DE,ENG_HDR
        LD BC,64
        LDIR
        LD A,1
        LD (X_INFO),A       ; ファイル名と W・U の案内を書き直す
        LD A,(ENG_HDR+5)
        AND 1
        JR Z,X_RX_SONG_1
        LD DE,X_MSG_EXPAND
        CALL X_PRSTR
        CALL X_EXPAND
        RET C
X_RX_SONG_1:
        ; 位置合わせの印の置き場所：展開後のデータの後ろから、圧縮データの写しが残っていればその手前まで（なければ 512KB まで）
        XOR A               ; 写しが残っているか（W で、圧縮した .X21 をそのまま書くため）
        LD (X_HASCOPY),A
        LD C,8
        LD DE,0
        LD A,(ENG_HDR+5)
        AND 1
        JR Z,X_RX_SONG_1B
        LD HL,(X_DST)
        LD DE,(ENG_HDR+18)
        OR A
        SBC HL,DE
        LD A,(ENG_HDR+20)
        LD B,A
        LD A,(X_DST+2)
        SBC A,B
        LD C,8
        LD DE,0
        JR C,X_RX_SONG_1B   ; 重ねて展開した（写しは残っていない）
        LD A,1
        LD (X_HASCOPY),A
        LD DE,(X_DST)
        LD A,(X_DST+2)
        LD C,A
X_RX_SONG_1B:
        LD HL,(ENG_HDR+18)
        LD A,(ENG_HDR+20)
        CALL ENG_CPINIT
        CALL ENG_RESET
        CALL ENG_MEASURE
        LD HL,0
        XOR A
        LD (X_STARTT),HL
        LD (X_STARTT+2),A
        LD A,(ENG_HDR+5)
        AND 4
        JR Z,X_RX_SONG_2
        LD HL,(ENG_HDR+27)
        LD (X_STARTT),HL
        LD A,(ENG_HDR+29)
        LD (X_STARTT+2),A
X_RX_SONG_2:
        LD A,1
        LD (X_SONGOK),A
        CALL SCR_RESETCH
        CALL X_TOSTART

        ; 「SONG OK LEN=xxxxxx ZX0 LOOP」
        LD DE,X_MSG_SONGOK
        CALL X_PRSTR
        LD HL,(ENG_HDR+18)
        LD A,(ENG_HDR+20)
        CALL X_PRHEX24
        LD A,(ENG_HDR+5)
        AND 1
        JR Z,X_RX_SONG_3
        LD DE,X_MSG_ZX0
        CALL X_PRSTR
X_RX_SONG_3:
        LD DE,X_MSG_LOOP
        LD A,(ENG_HDR+5)
        AND 2
        JR NZ,X_RX_SONG_4
        LD DE,X_MSG_NOLOOP
X_RX_SONG_4:
        CALL X_PRSTR
        CALL X_CRLF
        LD DE,X_MSG_STOP
        CALL X_PRSTATE
        OR A
        RET

; バンクRAM の X_RBANK・X_RPTR から BC バイト（1 以上）を ZX_BUF に写して、CRC を進める（W で曲を保存するとき）
; 入力: HL = CRC。出力: HL = CRC（窓はメインRAM に戻す。IX を壊す）
X_BANK2BUF:
        LD (X_B2BN),BC
        LD A,(X_RBANK)
        CALL ENG_WINSET
        LD IX,ZX_BUF
        LD DE,(X_RPTR)
X_K2B_1:
        LD A,(DE)
        LD (IX+0),A
        INC IX
        INC DE
        BIT 7,D
        JR Z,X_K2B_2
        LD D,0              ; 窓の終わりを越えたら次のバンクの先頭
        PUSH AF
        LD A,(X_RBANK)
        INC A
        LD (X_RBANK),A
        CALL ENG_WINSET
        POP AF
X_K2B_2:
        CALL CRC_BYTE
        LD BC,(X_B2BN)
        DEC BC
        LD (X_B2BN),BC
        LD A,B
        OR C
        JR NZ,X_K2B_1
        LD (X_RPTR),DE
        JP ENG_WINMAIN

; ZX_BUF の BC バイト（1 以上）を、バンクRAM の X_RBANK・X_RPTR に写して CRC を進める（HDD から曲を読むとき）
; 入力: HL = CRC。出力: HL = CRC（窓はメインRAM に戻す。IX を壊す）
X_BUF2BANK:
        LD (X_B2BN),BC
        LD A,(X_RBANK)
        CALL ENG_WINSET
        LD IX,ZX_BUF
        LD DE,(X_RPTR)
X_B2B_1:
        LD A,(IX+0)
        INC IX
        LD (DE),A
        INC DE
        BIT 7,D
        JR Z,X_B2B_2
        LD D,0              ; 窓の終わりを越えたら次のバンクの先頭
        PUSH AF
        LD A,(X_RBANK)
        INC A
        LD (X_RBANK),A
        CALL ENG_WINSET
        POP AF
X_B2B_2:
        CALL CRC_BYTE
        LD BC,(X_B2BN)
        DEC BC
        LD (X_B2BN),BC
        LD A,B
        OR C
        JR NZ,X_B2B_1
        LD (X_RPTR),DE
        JP ENG_WINMAIN

; PCM2 の1スロット：周波数の番号、置き場所の表（スロットの数、スロットごとに始まりと容量。KB）、
; スロット番号、ノート番号、長さ、スロットのチェックサム、波形（名前は送らない）。周波数か置き場所の表が今までと違えば、PCM2 をすべて未登録に
; してから受け取る（PCM1 で最大個数が変わったときと同じ）
X_RX_PCM2:
        LD DE,X_P2NEW       ; 周波数とスロットの数
        LD A,2
        CALL X_GETN
        JP C,X_RX_TO
        LD A,(X_P2NEW+1)    ; 1 ≦ スロットの数 ≦ 24
        OR A
        SCF
        JR Z,X_RX_P2NG
        CP X_P2SLOTS+1
        CCF
        JR C,X_RX_P2NG
        ADD A,A             ; 置き場所の表
        LD DE,X_P2NEW+2
        CALL X_GETN
        JP C,X_RX_TO
        LD A,7              ; スロット番号、ノート番号、長さ、チェックサム
        LD DE,X_P2SH
        CALL X_GETN
        JP C,X_RX_TO
        CALL SIO_RTS_OFF    ; 波形を受け取る直前まで、PC に待ってもらう
        PUSH HL
        CALL X_CHKP2
        POP HL
X_RX_P2NG:
        LD DE,X_MSG_BADPCM
        JP C,X_RX_DRAIN
        LD DE,X_MSG_RXPCM2  ; 「RECEIVING PCM2 05...」
        CALL X_PRSTR
        LD A,(X_P2SH)
        CALL X_PRDEC2
        LD DE,X_MSG_DOTS
        CALL X_PRSTR
        CALL X_CRLF
        PUSH HL
        LD A,(X_P2NEW+1)    ; 周波数か置き場所の表が違えば、今のものにする
        ADD A,A
        ADD A,2
        LD B,A
        LD HL,X_P2NEW
        LD DE,X_P2RT
X_RX_P2_1:
        LD A,(DE)
        CP (HL)
        JR NZ,X_RX_P2_2
        INC HL
        INC DE
        DJNZ X_RX_P2_1
        JR X_RX_P2_3
X_RX_P2_2:
        LD HL,X_P2NEW
        CALL X_P2SETRT
X_RX_P2_3:
        LD A,(X_P2SH)       ; このスロットは受け取り終わるまで使えない
        LD (X_P2I),A
        CALL X_P2ENTP
        PUSH HL
        LD BC,5
        ADD HL,BC
        LD (HL),0
        POP HL
        LD C,(HL)           ; GRAM の番地とバンク
        INC HL
        LD B,(HL)
        INC HL
        LD (X_P2PORT),BC
        LD A,(HL)
        CALL PX_SETGB
        POP HL
        CALL SIO_RTS_ON
        LD DE,(X_P2SH+2)    ; 長さ（48KB まで）
        ; 1バイトあたり約180クロック（125000bps の1バイトは 320 クロック。前は SIO_GETB と CRC_BYTE を呼んで約300 で、
        ; ティックの割込みが入ると取りこぼしていた）
        LD BC,IO_SIO_AC
X_RX_P2_4:
        IN A,(C)
        RRCA
        JR NC,X_RX_P2_I
        DEC C
        IN A,(C)
X_RX_P2_G:
        LD BC,(X_P2PORT)
        OUT (C),A
        INC BC
        LD (X_P2PORT),BC
        XOR H               ; ここから CRC_BYTE と同じ
        LD C,A
        LD B,CRC_TBL/256
        LD A,(BC)
        XOR L
        LD H,A
        INC B
        LD A,(BC)
        LD L,A
        LD BC,IO_SIO_AC
        DEC DE
        LD A,D
        OR E
        JP NZ,X_RX_P2_4
        JR X_RX_P2_E
; まだ届いていないとき：待ち始めに1回だけ置き場を見て（SIO.ASM の説明）、なければ待つ。約0.8秒来なければ打ち切る
X_RX_P2_I:
        CALL SIO_POP
        JR C,X_RX_P2_G
        PUSH HL
        LD HL,0             ; 65536回
X_RX_P2_I1:
        IN A,(C)
        RRCA
        JR C,X_RX_P2_I2
        DEC HL
        LD A,H
        OR L
        JR NZ,X_RX_P2_I1
        POP HL
        JP X_RX_P2TO
X_RX_P2_I2:
        DEC C
        IN A,(C)
X_RX_P2_I3:
        POP HL
        JR X_RX_P2_G
X_RX_P2_E:
        CALL X_GETCRC
        JP C,X_RX_P2TO
        JP NZ,X_RX_P2CRC
        CALL SIO_RTS_OFF
        ; GRAM から読み直して、スロットのチェックサムと比べる
        CALL X_P2ENTP
        LD E,(HL)
        INC HL
        LD D,(HL)
        LD (X_P2PORT),DE
        LD DE,(X_P2SH+2)
        LD HL,0FFFFH
X_RX_P2_5:
        LD BC,(X_P2PORT)
        IN A,(C)
        INC BC
        LD (X_P2PORT),BC
        CALL CRC_BYTE
        DEC DE
        LD A,D
        OR E
        JR NZ,X_RX_P2_5
        XOR A
        CALL PX_SETGB
        LD DE,(X_P2SH+5)
        OR A
        SBC HL,DE
        LD DE,X_MSG_GRAMNG
        JP NZ,X_RX_ERR
        CALL X_P2DONE
        ; 「PCM2 05 OK」（名前は出さない。X1 側の PCM の名前はなくした）
        LD DE,X_MSG_PCM2
        CALL X_PRSTR
        LD A,(X_P2I)
        CALL X_PRDEC2
        LD DE,X_MSG_OK
        CALL X_PRSTR
        CALL SCR_PCMLIST
        JP X_IDLE
X_RX_P2TO:
        XOR A
        CALL PX_SETGB
        JP X_RX_TO
X_RX_P2CRC:
        XOR A
        CALL PX_SETGB
        JP X_RX_CRCNG

; PCM2 のスロット X_P2I を使えるようにし、ティック数・長さ・チェックサム・ノート番号（X_P2SH の長さ・チェックサム・ノート番号）を
; 控える（受け取ったとき・HDD から読んだとき）
X_P2DONE:
        CALL X_P2ENTP
        INC HL
        INC HL
        INC HL
        PUSH HL
        LD HL,(X_P2SH+2)    ; ティック数（PCM_TICKS）
        LD E,0
        LD A,(PX2_RATE)
        CALL PCM_TICKS
        EX DE,HL
        POP HL
        LD (HL),E
        INC HL
        LD (HL),D
        INC HL
        LD (HL),1
        LD A,(X_P2I)        ; 長さとチェックサム：X_P2LENS・X_P2CRCS + スロット × 2
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2LENS
        ADD HL,DE
        LD DE,(X_P2SH+2)
        LD (HL),E
        INC HL
        LD (HL),D
        LD DE,X_P2SLOTS*2-1
        ADD HL,DE
        LD DE,(X_P2SH+5)
        LD (HL),E
        INC HL
        LD (HL),D
        LD A,(X_P2I)        ; ノート番号：P2_NOTE + スロット
        ADD A,80H           ; P2_NOTE の下位
        LD L,A
        LD H,P2_NOTE/256
        LD A,(X_P2SH+1)
        LD (HL),A
        JP X_N2SBUILD

; PCM1・PCM2 のノート番号を「36 ＋ スロット番号」にする（起動したとき・すべてを無効にしたとき）
X_NOTE1INIT:
        LD HL,PCM_NOTE
        LD B,64
        JR X_NOTEINIT
X_NOTE2INIT:
        LD HL,P2_NOTE
        LD B,X_P2SLOTS
X_NOTEINIT:
        LD A,36
X_NOTEINIT_1:
        LD (HL),A
        INC HL
        INC A
        DJNZ X_NOTEINIT_1
        JP X_N2SBUILD

; ノート番号 → スロットの表（X_N2S1・X_N2S2。128バイトずつ。$FF：そのノート番号のスロットはない）を作り直す。
; 受け取っているスロットだけ。同じノート番号のスロットが2つあれば番号の小さいほう（PC は出力と送信の前にエラーにする）。
; PCM を受け取ったとき・読んだとき・すべてを無効にしたとき（X_NOTEINIT）に呼ぶ。CY = 0 で戻る（AF, BC, DE, HL を壊す）
X_N2SBUILD:
        LD HL,X_N2S1
        LD DE,X_N2S1+1
        LD BC,255
        LD (HL),0FFH
        LDIR                ; X_N2S1 と X_N2S2 は続けて置いてある
        LD A,(ENG_PCMMAX)
        OR A
        JR Z,X_N2SB_2
        LD B,A
X_N2SB_1:
        LD C,B              ; C = スロット（後ろから。番号の小さいほうが残る）
        DEC C
        LD H,PCM_VALID/256
        LD L,C
        LD A,(HL)
        OR A
        JR Z,X_N2SB_1N
        LD A,C              ; ノート番号：PCM_NOTE + スロット
        ADD A,40H           ; PCM_NOTE の下位
        LD L,A
        LD H,PCM_NOTE/256
        LD A,(HL)
        LD HL,X_N2S1
        CALL X_N2SPUT
X_N2SB_1N:
        DJNZ X_N2SB_1
X_N2SB_2:
        LD A,(X_P2MAX)
        OR A
        RET Z
        LD B,A
X_N2SB_3:
        LD C,B
        DEC C
        LD A,C
        CALL PX2_ENT        ; 受け取り済み：PX2_TBL + スロット × 6 + 5
        LD DE,5
        ADD HL,DE
        LD A,(HL)
        OR A
        JR Z,X_N2SB_3N
        LD A,C              ; ノート番号：P2_NOTE + スロット
        ADD A,80H           ; P2_NOTE の下位
        LD L,A
        LD H,P2_NOTE/256
        LD A,(HL)
        LD HL,X_N2S2
        CALL X_N2SPUT
X_N2SB_3N:
        DJNZ X_N2SB_3
        OR A
        RET
; 表 HL のノート番号 A の所にスロット C を書く（B, C は保つ）
X_N2SPUT:
        AND 7FH
        ADD A,L
        LD L,A
        JR NC,X_N2SPUT_1
        INC H
X_N2SPUT_1:
        LD (HL),C
        RET

; 受け取った PCM2 の本体の先頭（X_P2NEW・X_P2SH）を確かめる。おかしければ CY = 1
; 置き場所：容量 > 0 で、バンクをまたがない（始まり < 48 なら 始まり＋容量 ≦ 48、そうでなければ ≦ 96）。
; スロット番号 < スロットの数、0 < 長さ ≦ 容量 × 1024、本体の長さ = 2 ＋ スロットの数 × 2 ＋ 14 ＋ 長さ
X_CHKP2:
        LD A,(X_P2NEW)      ; 周波数の番号 < 4
        CP 4
        CCF
        RET C
        LD A,(X_P2NEW+1)
        LD B,A
        LD HL,X_P2NEW+2
        CALL X_CHKPT
        RET C
        LD A,(X_P2SH)       ; スロット番号 < スロットの数
        LD C,A
        LD A,(X_P2NEW+1)
        DEC A
        CP C
        RET C
        LD A,C              ; 容量 × 4 = 長さの上限の中位
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2NEW+3
        ADD HL,DE
        LD A,(HL)
        ADD A,A
        ADD A,A
        LD D,A
        LD A,(X_P2SH+4)    ; 長さの上位は 0
        OR A
        SCF
        RET NZ
        LD HL,(X_P2SH+2)
        LD A,H
        OR L
        SCF
        RET Z
        LD A,H              ; 長さ ≦ 上限
        CP D
        JR C,X_CHKP2_3
        SCF
        RET NZ
        LD A,L
        OR A
        SCF
        RET NZ
X_CHKP2_3:
        LD A,(X_P2NEW+1)    ; 本体の長さ ＝ 2 ＋ スロットの数 × 2 ＋ 7 ＋ 波形の長さ
        ADD A,A
        ADD A,9
        LD E,A
        LD D,0
        ADD HL,DE
        LD DE,(X_LEN)
        OR A
        SBC HL,DE
        SCF
        RET NZ
        LD A,(X_LEN+2)
        OR A
        RET Z
        SCF
        RET

; 置き場所の表（HL、B 個）を確かめる：容量 > 0 で、バンクをまたがない（始まり < 48 なら 始まり＋容量 ≦ 48、
; そうでなければ ≦ 96）。おかしければ CY = 1
X_CHKPT:
        LD A,(HL)           ; 始まり
        INC HL
        LD C,(HL)           ; 容量
        INC HL
        LD D,48
        CP D
        JR C,X_CHKPT_1
        LD D,96
X_CHKPT_1:
        INC C
        DEC C
        SCF
        RET Z
        ADD A,C
        RET C
        LD E,A
        LD A,D
        CP E                ; 終わり > バンクの終わりなら CY = 1
        RET C
        DJNZ X_CHKPT
        OR A
        RET

; 2ch目の PCM の表を消し（すべて未登録、スロットの数 0）、GRAM のバンクを0に戻して、一覧を書き直す（HL, DE, BC を壊す）
X_P2CLR:
        LD HL,PX2_TBL
        LD DE,PX2_TBL+1
        LD BC,64*6-1
        LD (HL),0
        LDIR
        LD HL,X_P2LENS      ; 長さとチェックサム
        LD DE,X_P2LENS+1
        LD BC,X_P2SLOTS*4-1
        LD (HL),0
        LDIR
        CALL X_NOTE2INIT
        XOR A
        LD (X_P2MAX),A
        LD (X_PAGE+1),A
        LD A,(PX_GWROTE)    ; 起動したときは $1FD0 に書かない（画面の表示モードを変えないように）
        OR A
        JR Z,X_P2CLR_1
        XOR A
        CALL PX_SETGB
X_P2CLR_1:
        JP SCR_PCMLIST

; HL の周波数の番号・スロットの数・置き場所の表（X_P2RT と同じ並び）を今のものにする。PCM2 はすべて未登録になり、
; 表の GRAM の番地とバンクを決め直す（番地 = $4000 ＋ (始まり mod 48) × 1024、バンク = 始まり ≧ 48）
X_P2SETRT:
        PUSH HL
        CALL X_P2CLR
        POP HL
        INC HL
        LD A,(HL)
        DEC HL
        ADD A,A
        ADD A,2
        LD C,A
        LD B,0
        LD DE,X_P2RT
        LDIR
        XOR A
        LD (X_P2I),A
X_P2SETRT_1:
        LD A,(X_P2I)
        LD HL,X_P2MAX
        CP (HL)
        RET Z
        ADD A,A
        LD L,A
        LD H,0
        LD DE,X_P2RT+2
        ADD HL,DE
        LD A,(HL)           ; 始まり（KB）
        LD C,0
        CP 48
        JR C,X_P2SETRT_2
        SUB 48
        INC C
X_P2SETRT_2:
        ADD A,A
        ADD A,A
        ADD A,40H
        LD B,A
        CALL X_P2ENTP
        LD (HL),0
        INC HL
        LD (HL),B
        INC HL
        LD (HL),C
        LD HL,X_P2I
        INC (HL)
        JR X_P2SETRT_1

; 2ch目の PCM の表の、X_P2I 番目の場所 → HL（BC, DE は保つ。A を壊す）
X_P2ENTP:
        LD A,(X_P2I)
        JP PX2_ENT

; PCM の X1 でのファイル名（8文字。U で .P21 に保存するときの名前。PC は PCM を送る前に送る）
X_RX_PNAME:
        LD A,(X_LEN+2)
        OR A
        JR NZ,X_RX_PNAME_NG
        PUSH HL
        LD HL,(X_LEN)
        LD DE,8
        OR A
        SBC HL,DE
        POP HL
        JR NZ,X_RX_PNAME_NG
        LD DE,X_P2NEW
        LD A,8
        CALL X_GETN
        JP C,X_RX_TO
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        LD HL,X_P2NEW
        LD DE,X_PNAME
        LD BC,8
        LDIR
        JP X_IDLE
X_RX_PNAME_NG:
        LD DE,X_MSG_BADTYPE
        JP X_RX_DRAIN

; PCM を消す（本体なし）：PCM1 と PCM2 の登録をすべて消す。PC の [ 一括転送 ] が、
; スロットを送る前に送る（PC にないスロットや PCM2 が X1 に残らないように）
X_RX_PCLR:
        PUSH HL
        LD HL,(X_LEN)
        LD A,(X_LEN+2)
        OR H
        OR L
        POP HL
        JR NZ,X_RX_PNAME_NG
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        CALL ENG_PCMSTOPALL
        CALL SEL_P1CLR
        CALL X_P2CLR
        LD DE,X_MSG_PCLR
        CALL X_PRSTR
        JP X_IDLE

; HDD に書くファイル（開発用）：本体はファイル名（8文字＋拡張子3文字）と中身。中身はバンクRAM の先頭に
; 受け取るので、曲データは消える。書く場所と、同じ名前があるときの確かめは W と同じ（SAVE.ASM の SV_FILE）
X_RX_FILE:
        LD DE,X_MSG_RXFILE
        CALL X_RXMSG
        LD A,(X_LEN+2)      ; 本体は 64KB 未満で、名前の後ろに1バイト以上
        OR A
        JR NZ,X_RX_FILE_NG
        PUSH HL
        LD HL,(X_LEN)
        LD DE,12
        OR A
        SBC HL,DE
        POP HL
        JR C,X_RX_FILE_NG
        LD DE,X_P2NEW       ; 名前
        LD A,11
        CALL X_GETN
        JP C,X_RX_TO
        PUSH HL
        LD HL,(X_LEN)
        LD DE,11
        OR A
        SBC HL,DE
        EX DE,HL
        POP HL
        XOR A
        LD (X_SONGOK),A
        LD (ENG_STATE),A
        LD (X_RBANK),A
        LD (X_RPTR),A
        LD (X_RPTR+1),A
        CALL X_RECVBANK
        JP C,X_RX_TO
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        CALL SIO_RTS_OFF
        CALL SV_FILE
        JP X_IDLE
X_RX_FILE_NG:
        LD DE,X_MSG_BADFILE
        JP X_RX_DRAIN

; X1 のプログラム（開発用）：X21PLAY.BIN（低い番地の部分、続けて高い番地の部分）をバンクRAM の先頭に受け取り、
; 入れ替わって起動し直す。バンクRAM の曲データは消える
X_RX_PROG:
        LD DE,X_MSG_RXPROG
        CALL X_RXMSG
        LD A,(X_LEN+2)      ; 長さは 64KB 未満
        OR A
        JR NZ,X_RX_PROG_NG
        LD (X_SONGOK),A
        LD (ENG_STATE),A
        LD (X_RBANK),A
        LD (X_RPTR),A
        LD (X_RPTR+1),A
        LD DE,(X_LEN)
        CALL X_RECVBANK
        JP C,X_RX_TO
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        CALL SIO_RTS_OFF
        ; 先頭の4バイト：低い番地の部分の長さ（4 以上、$7E00 以下）＋ 高い番地の部分の長さ ＝ 全体。高い番地の部分の先頭は JP X_START
        XOR A
        CALL ENG_WINSET
        LD HL,(0000H)
        LD DE,(0002H)
        CALL ENG_WINMAIN
        PUSH HL
        LD BC,7E01H
        OR A
        SBC HL,BC
        POP HL
        JR NC,X_RX_PROG_BAD
        LD A,H
        OR A
        JR NZ,X_RX_PROG_1
        LD A,L
        CP 4
        JR C,X_RX_PROG_BAD
X_RX_PROG_1:
        PUSH HL
        ADD HL,DE
        LD DE,(X_LEN)
        OR A
        SBC HL,DE
        POP HL
        JR NZ,X_RX_PROG_BAD
        XOR A
        CALL ENG_POS
        CALL ENG_WINSET
        LD B,(HL)
        CALL ENG_WINMAIN
        LD A,B
        CP 0C3H
        JR Z,X_RX_PROG_2
X_RX_PROG_BAD:
        LD DE,X_MSG_BADPROG
        CALL X_PRSTR
        JP X_IDLE
X_RX_PROG_NG:
        LD DE,X_MSG_BADPROG
        JP X_RX_DRAIN
X_RX_PROG_2:
        LD DE,X_MSG_PROG
        CALL X_PRSTR
        ; 終了するときと同じように元に戻す。GRAM は消すだけで、見せない（新しい本体がまた隠す）
        DI
        XOR A
        LD (ENG_STATE),A
        CALL ENG_SILENCE
        CALL PX_CLRGRAM
        CALL SCR_PALOFF
        CALL X_INTOFF
        CALL SIO_LSXINIT
        CALL ENG_WINMAIN
        ; 写し役を、どちらの部分とも重ならない ZX_BUF（$B200〜。高い番地の部分は $AA00 より前で終わる）に置いて飛ぶ
        LD HL,X_STUB
        LD DE,X_STUBAT
        LD BC,X_STUB_END-X_STUB
        LDIR
        JP X_STUBAT

; 写し役（X_STUBAT に写して使う。割込みは止めたまま）：バンクRAM の先頭からの X21PLAY.BIN を、
; 低い番地の部分は $0200 へ、高い番地の部分は $8000 へ写して起動する。
; 低い番地へは窓を通して写せないので、1バイトずつ窓をバンクRAM にして読み、メインRAM に戻して書く
X_STUBAT    EQU ZX_BUF      ; 展開用のバッファ（自分の領域）
X_STUBBK    EQU ZX_BUF+0FFH ; 読んでいるバンク
X_STUB:
        LD SP,X_STACK
        XOR A
        LD (X_STUBBK),A
        LD BC,IO_BANK
        OUT (C),A
        LD HL,(0000H)       ; 低い番地の部分の長さ
        LD DE,(0002H)       ; 高い番地の部分の長さ
        LD A,10H
        OUT (C),A
        PUSH DE
        LD B,H
        LD C,L
        LD HL,0
        LD DE,X_LOW
        CALL X_STUBAT+X_STUB_CP-X_STUB
        POP BC
        LD DE,8000H
        CALL X_STUBAT+X_STUB_CP-X_STUB
        EI
        JP 8000H
; BC バイトを、バンク（X_STUBBK）の HL から DE へ写す（窓の終わりを越えたら次のバンクの先頭）
X_STUB_CP:
        PUSH BC
        LD BC,IO_BANK
        LD A,(X_STUBBK)
        OUT (C),A
        LD A,(HL)
        EX AF,AF'
        LD A,10H
        OUT (C),A
        EX AF,AF'
        LD (DE),A
        INC DE
        INC HL
        BIT 7,H
        JR Z,X_STUB_CP1
        LD H,0
        LD A,(X_STUBBK)
        INC A
        LD (X_STUBBK),A
X_STUB_CP1:
        POP BC
        DEC BC
        LD A,B
        OR C
        JR NZ,X_STUB_CP
        RET
X_STUB_END:

; 曲データの先頭部分を確かめ、本体を置く場所（X_DST）を決める。おかしければ CY = 1
X_CHKHDR:
        LD HL,X_HDR
        LD DE,X_MAGIC_S
        LD B,4
X_CHKHDR_1:
        LD A,(DE)
        CP (HL)
        JP NZ,X_CHKHDR_NG
        INC HL
        INC DE
        DJNZ X_CHKHDR_1
        LD A,(HL)           ; 形式の版（3。+6 は PCM のマスターの音量）
        CP 3
        JP NZ,X_CHKHDR_NG
        LD A,(X_HDR+6)      ; PCM のマスターの音量：変わったら音量の段の表を作り直す
        LD HL,PCM_MASTER
        CP (HL)
        JR Z,X_CHKHDR_0
        LD (HL),A
        LD A,1
        LD (PCM_TDIRTY),A
X_CHKHDR_0:
        ; 本体の長さ ＋ 64 ＝ 送られてきた長さ（ファイルの長さ）
        LD HL,(X_HDR+21)
        LD A,(X_HDR+23)
        LD DE,64
        ADD HL,DE
        ADC A,0
        LD B,A
        LD DE,(X_LEN)
        OR A
        SBC HL,DE
        JP NZ,X_CHKHDR_NG
        LD A,(X_LEN+2)
        CP B
        JP NZ,X_CHKHDR_NG
        ; 圧縮なし：先頭に置く。展開後と本体の長さは同じで、512KB 以下
        LD HL,0
        XOR A
        LD (X_DST),HL
        LD (X_DST+2),A
        LD A,(X_HDR+5)
        AND 1
        JR NZ,X_CHKHDR_2
        LD HL,(X_HDR+18)
        LD DE,(X_HDR+21)
        OR A
        SBC HL,DE
        JP NZ,X_CHKHDR_NG
        LD A,(X_HDR+20)
        LD B,A
        LD A,(X_HDR+23)
        CP B
        JP NZ,X_CHKHDR_NG
        LD HL,(X_HDR+21)
        JP X_LE512
X_CHKHDR_2:
        ; 圧縮あり：展開後が 512KB 以下。本体はバンクRAM の終わりに詰めて置く（512KB − 本体の長さ）
        LD HL,(X_HDR+18)
        LD A,(X_HDR+20)
        CALL X_LE512
        RET C
        LD HL,(X_HDR+21)
        LD A,(X_HDR+23)
        CALL X_LE512
        RET C
        LD HL,(X_HDR+21)
        LD A,(X_HDR+23)
        LD B,A
        EX DE,HL
        LD HL,0
        OR A
        SBC HL,DE
        LD A,8
        SBC A,B
        LD (X_DST),HL
        LD (X_DST+2),A
        OR A
        RET
X_CHKHDR_NG:
        SCF
        RET

; A:HL が 512KB（$080000）以下なら CY = 0、超えていれば CY = 1（A を壊す）
X_LE512:
        CP 8
        CCF
        RET NC
        RET NZ
        LD A,H
        OR L
        RET Z
        SCF
        RET

; 受け取ってバンクRAM の X_RBANK・X_RPTR から書き、CRC を進める（窓の終わりを越えたら次のバンク）
; 入力: HL = CRC、A = 長さの上位、DE = 長さの下位（1 以上）
; 出力: HL = CRC。CY = 1 なら約0.8秒来なかった（窓はメインRAM に戻す。IX を壊す）
; 窓の終わりまでを一続きで受け取り、1バイトあたり約150クロック（125000bps の1バイトは 320 クロック。前は約280 で、
; ティックの割込みが入ると取りこぼしていた）
X_RECVBANK:
        LD (X_RLEN),DE
        LD (X_RLEN+2),A
        LD A,(X_RBANK)
        CALL ENG_WINSET
        LD IX,(X_RPTR)
X_RB_NEXT:
        LD DE,(X_RLEN)      ; 残りが 0 なら終わり
        LD A,(X_RLEN+2)
        OR D
        OR E
        JR Z,X_RB_END
        PUSH HL
        PUSH IX             ; HL ＝ 窓の終わりまでの数（1〜$8000）
        POP BC
        LD HL,8000H
        OR A
        SBC HL,BC
        LD A,(X_RLEN+2)     ; 残りのほうが少なければ、残りだけ
        OR A
        JR NZ,X_RB_N1
        PUSH HL
        SBC HL,DE
        POP HL
        JR C,X_RB_N1
        EX DE,HL
X_RB_N1:
        EX DE,HL            ; DE ＝ 今回の数。残りから引く
        LD HL,(X_RLEN)
        OR A
        SBC HL,DE
        LD (X_RLEN),HL
        LD A,(X_RLEN+2)
        SBC A,0
        LD (X_RLEN+2),A
        POP HL
        LD BC,IO_SIO_AC
X_RB_LOOP:
        IN A,(C)
        RRCA
        JR NC,X_RB_IDLE
        DEC C
        IN A,(C)
X_RB_GOT:
        LD (IX+0),A
        INC IX
        XOR H               ; ここから CRC_BYTE と同じ
        LD C,A
        LD B,CRC_TBL/256
        LD A,(BC)
        XOR L
        LD H,A
        INC B
        LD A,(BC)
        LD L,A
        LD BC,IO_SIO_AC
        DEC DE
        LD A,D
        OR E
        JP NZ,X_RB_LOOP
        PUSH HL             ; 窓の終わりなら、次のバンクの先頭
        PUSH IX
        POP HL
        BIT 7,H
        POP HL
        JR Z,X_RB_NEXT
        LD IX,0
        LD A,(X_RBANK)
        INC A
        LD (X_RBANK),A
        CALL ENG_WINSET
        JR X_RB_NEXT
X_RB_END:
        LD (X_RPTR),IX
        CALL ENG_WINMAIN
        OR A
        RET
; まだ届いていないとき：待ち始めに1回だけ置き場を見て（SIO.ASM の説明）、なければ待つ。65536回 × 約49クロック ≒ 0.8秒 来なければ打ち切る
X_RB_IDLE:
        CALL SIO_POP
        JR C,X_RB_GOT
        PUSH HL
        LD HL,0             ; 65536回
X_RB_I1:
        IN A,(C)
        RRCA
        JR C,X_RB_I2
        DEC HL
        LD A,H
        OR L
        JR NZ,X_RB_I1
        POP HL
        LD (X_RPTR),IX
        CALL ENG_WINMAIN
        SCF
        RET
X_RB_I2:
        DEC C
        IN A,(C)
X_RB_I3:
        POP HL
        JR X_RB_GOT

; 圧縮された本体（X_DST から）を、バンク0 から重ねて展開する。おかしければ CY = 1
; 各バンクの展開先の終わりが、そのバンクの圧縮データの始まりを越えないことを先に確かめる
X_EXPAND:
        LD HL,(X_DST)
        LD A,(X_DST+2)
        CALL ENG_POS
        LD (ZX_IBANK),A
        LD (ZX_IPTR),HL
        XOR A
        LD (ZX_OBANK),A
        CALL ZX_FILL
        LD (X_SRC),HL       ; バッファの中の今の位置
        LD HL,(ENG_HDR+18)  ; 残りの長さ
        LD (X_REM),HL
        LD A,(ENG_HDR+20)
        LD (X_REM+2),A
        XOR A
        LD (ZX_OBANK),A
        LD H,A
        LD L,A
        LD (X_OEND),HL
        LD (X_OEND+2),A
X_EXPAND_1:
        ; このバンクで展開する長さ（残りが 32KB より多ければ 32KB）
        LD HL,(X_REM)
        LD A,(X_REM+2)
        OR A
        JR NZ,X_EXPAND_2
        BIT 7,H
        JR Z,X_EXPAND_3
X_EXPAND_2:
        LD HL,8000H
X_EXPAND_3:
        LD (X_BLEN),HL
        ; 展開先の終わり（X_OEND）≦ 圧縮データの今の位置（バッファへ次に写す位置 −（$C000 − バッファの中の位置））
        LD DE,(X_OEND)
        ADD HL,DE
        LD (X_OEND),HL
        LD A,(X_OEND+2)
        ADC A,0
        LD (X_OEND+2),A
        LD HL,(X_SRC)
        EX DE,HL
        LD HL,0C000H
        OR A
        SBC HL,DE
        PUSH HL
        LD A,(ZX_IBANK)
        LD HL,(ZX_IPTR)
        CALL X_LIN
        POP DE
        AND A
        SBC HL,DE
        SBC A,0
        LD B,A
        LD DE,(X_OEND)
        AND A
        SBC HL,DE
        LD A,(X_OEND+2)
        LD C,A
        LD A,B
        SBC A,C
        JR C,X_EXPAND_NG
        ; 展開して、長さが合っているかを見る
        LD A,(ZX_OBANK)
        CALL ENG_WINSET
        LD HL,(X_SRC)
        LD DE,0
        CALL ZX_DEC
        LD (X_SRC),HL
        LD HL,(X_BLEN)
        OR A
        SBC HL,DE
        JR NZ,X_EXPAND_NG
        LD DE,(X_BLEN)
        LD HL,(X_REM)
        LD A,(X_REM+2)
        OR A
        SBC HL,DE
        SBC A,0
        LD (X_REM),HL
        LD (X_REM+2),A
        OR H
        OR L
        JR Z,X_EXPAND_9
        LD A,(ZX_OBANK)
        INC A
        LD (ZX_OBANK),A
        JP X_EXPAND_1
X_EXPAND_9:
        CALL ENG_WINMAIN
        OR A
        RET
X_EXPAND_NG:
        CALL ENG_WINMAIN
        SCF
        RET

; バンク A・窓の中の番地 HL を、曲データの中の位置 A:HL にする（ENG_POS の逆）
X_LIN:
        SRL A
        RET NC
        SET 7,H
        RET

; PCM 1スロット：先頭の9バイトを確かめ、波形を EMM のスロットの位置に受け取る
X_RX_PCM:
        LD DE,X_PHDR
        LD A,9
        CALL X_GETN
        JP C,X_RX_TO
        CALL SIO_RTS_OFF    ; 波形を受け取る直前まで、PC に待ってもらう（その間に届いたバイトがあふれないように）
        PUSH HL
        CALL X_CHKPCM
        POP HL
        LD DE,X_MSG_BADPCM
        JP C,X_RX_DRAIN
        LD DE,X_MSG_RXPCM   ; 「RECEIVING PCM1 05...」
        CALL X_PRSTR
        LD A,(X_P_SLOT)
        CALL X_PRDEC2
        LD DE,X_MSG_DOTS
        CALL X_PRSTR
        CALL X_CRLF
        ; 最大個数か周波数が今までと違えば、EMM の PCM をすべて無効にする（PCM は自分の周波数で
        ; 鳴らすので、周波数の違うスロットを混ぜない）
        PUSH HL
        LD A,(X_P_RATE)
        LD HL,ENG_PCMRATE
        CP (HL)
        LD A,(X_P_MAX)
        LD HL,ENG_PCMMAX
        JR NZ,X_RX_PCM_0
        CP (HL)
        JR Z,X_RX_PCM_1
X_RX_PCM_0:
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
X_RX_PCM_1:
        LD A,(X_P_SLOT)
        LD L,A
        LD H,PCM_VALID/256
        LD (HL),0
        ADD A,A
        ADD A,40H           ; PCM_ADRT の下位
        LD L,A
        LD A,(HL)
        INC L
        LD E,(HL)
        LD H,A
        LD L,0
        CALL EMM_SETADR
        POP HL
        CALL SIO_RTS_ON
        LD DE,(X_P_LEN)
        LD A,(X_P_LEN+2)
        CALL SIO_RECV_EMM
        JP C,X_RX_TO
        CALL X_GETCRC
        JP C,X_RX_TO
        JP NZ,X_RX_CRCNG
        CALL SIO_RTS_OFF
        ; EMM から読み直して、スロットのチェックサムと比べる
        LD A,(X_P_SLOT)
        ADD A,A
        ADD A,40H
        LD L,A
        LD H,PCM_VALID/256
        LD A,(HL)
        INC L
        LD E,(HL)
        LD H,A
        LD L,0
        CALL EMM_SETADR
        LD HL,0FFFFH
        LD DE,(X_P_LEN)
        LD A,(X_P_LEN+2)
        CALL CRC_EMM
        LD DE,(X_P_CRC)
        OR A
        SBC HL,DE
        JR Z,X_RX_PCM_2
        LD DE,X_MSG_EMMNG
        CALL X_PRSTR
        JP X_IDLE
X_RX_PCM_2:
        ; スロットの波形の後ろを無音（$80）で埋める（「PCM停止」まで読み続けるため）
        ; EMM の位置は、読み直したので波形の終わりの次。埋める長さ = スロットの大きさ − 長さ
        LD HL,(X_P_LEN)
        LD A,(X_P_LEN+2)
        LD C,A
        LD A,(PCM_VALID+42H) ; スロットの大きさ（PCM_ADRT のスロット1 の中位・上位）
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
        LD (X_CNTH),A
        LD BC,IO_EMM_D
        LD L,80H
        JR X_RX_PCM_F2
X_RX_PCM_F1:
        OUT (C),L
        DEC DE
X_RX_PCM_F2:
        LD A,D
        OR E
        JR NZ,X_RX_PCM_F1
        LD A,(X_CNTH)
        OR A
        JR Z,X_RX_PCM_F3
        DEC A
        LD (X_CNTH),A
        JR X_RX_PCM_F1
X_RX_PCM_F3:
        ; 受け取り済みにし、長さと名前を控える
        LD A,(X_P_SLOT)
        LD L,A
        LD H,PCM_VALID/256
        LD (HL),1
        LD L,A              ; 長さ：PCM_LEN + スロット × 3
        LD H,0
        LD D,H
        LD E,L
        ADD HL,HL
        ADD HL,DE
        LD DE,PCM_LEN
        ADD HL,DE
        EX DE,HL
        LD HL,X_P_LEN
        LD BC,3
        LDIR
        LD A,(X_P_SLOT)     ; ノート番号：PCM_NOTE + スロット
        ADD A,40H           ; PCM_NOTE の下位
        LD L,A
        LD H,PCM_NOTE/256
        LD A,(X_P_NOTE)
        LD (HL),A
        CALL X_N2SBUILD
        LD A,(X_P_SLOT)     ; チェックサム：PCM_CRC + スロット × 2（HDD から NDX を読むとき、同じなら読まない）
        ADD A,A
        LD L,A
        LD H,0
        LD DE,PCM_CRC
        ADD HL,DE
        LD DE,(X_P_CRC)
        LD (HL),E
        INC HL
        LD (HL),D
        ; 「PCM1 05 OK」（名前は出さない）
        LD DE,X_MSG_PCM
        CALL X_PRSTR
        LD A,(X_P_SLOT)
        CALL X_PRDEC2
        LD DE,X_MSG_OK
        CALL X_PRSTR
        LD A,(X_P_RATE)     ; 試聴の周波数
        LD (ENG_PCMRATE),A
        CALL SCR_PCMLIST
        JP X_IDLE

; 受け取った PCM の先頭16バイトを確かめる（周波数、最大個数、スロット番号、長さ）。おかしければ CY = 1
X_CHKPCM:
        LD A,(X_P_RATE)
        CP 4
        JR NC,X_CHKPCM_NG
        ; 最大個数 → スロットの大きさ（D:E:$00）
        LD A,(X_P_MAX)
        LD HL,X_SIZETBL
        LD B,4
X_CHKPCM_1:
        CP (HL)
        JR Z,X_CHKPCM_2
        INC HL
        INC HL
        INC HL
        DJNZ X_CHKPCM_1
        JR X_CHKPCM_NG
X_CHKPCM_2:
        INC HL
        LD E,(HL)
        INC HL
        LD D,(HL)
        ; スロット番号 < 最大個数
        LD A,(X_P_SLOT)
        LD C,A
        LD A,(X_P_MAX)
        DEC A
        CP C
        JR C,X_CHKPCM_NG
        ; 長さ ≦ スロットの大きさ
        LD A,(X_P_LEN+2)
        CP D
        JR C,X_CHKPCM_3
        JR NZ,X_CHKPCM_NG
        LD A,(X_P_LEN+1)
        CP E
        JR C,X_CHKPCM_3
        JR NZ,X_CHKPCM_NG
        LD A,(X_P_LEN)
        OR A
        JR NZ,X_CHKPCM_NG
X_CHKPCM_3:
        ; 本体の長さ ＝ 9 ＋ 波形の長さ
        LD HL,(X_P_LEN)
        LD A,(X_P_LEN+2)
        LD BC,9
        ADD HL,BC
        ADC A,0
        LD B,A
        LD DE,(X_LEN)
        OR A
        SBC HL,DE
        JR NZ,X_CHKPCM_NG
        LD A,(X_LEN+2)
        CP B
        JR NZ,X_CHKPCM_NG
        OR A
        RET
X_CHKPCM_NG:
        SCF
        RET

; 最大個数、スロットの大きさの中位、上位
X_SIZETBL:
        DB 8,00H,02H        ; 128KB
        DB 16,00H,01H       ; 64KB
        DB 32,80H,00H       ; 32KB
        DB 64,40H,00H       ; 16KB

; 受信中であることを 24行目に出す（書く間は RTS を下げて PC に待ってもらう。HL, BC は保つ）
X_RXMSG:
        PUSH HL
        PUSH BC
        CALL SIO_RTS_OFF
        CALL X_PRSTR
        CALL X_CRLF
        CALL SIO_RTS_ON
        POP BC
        POP HL
        RET

; 受信のエラー（どれも 24行目に出す予定のもの。今は文字を流して出す）
X_RX_GONE:                  ; 始まりの印が来ないまま止まった（ノイズなど）
        CALL SIO_RTS_OFF
        JP X_IDLE
X_RX_TO:
        CALL SIO_RTS_OFF
        LD DE,X_MSG_TIMEOUT
        JR X_RX_ERR
X_RX_CRCNG:
        CALL SIO_RTS_OFF
        LD DE,X_MSG_CRCNG
X_RX_ERR:                   ; DE のメッセージを出して待機に戻る
        CALL X_PRERR
        JP X_IDLE
X_RX_EXPNG:
        XOR A
        LD (X_SONGOK),A
        LD DE,X_MSG_EXPNG
        CALL X_PRSTR
        JP X_IDLE
X_RX_DRAIN:                 ; DE のメッセージを出し、止まるまで読み捨てる
        CALL X_PRERR
        CALL SIO_RTS_ON     ; RTS を下げていたときも、残りを送ってもらって捨てる
X_RX_DRAIN_1:
        CALL SIO_GETB
        JR NC,X_RX_DRAIN_1
        CALL SIO_RTS_OFF
        JP X_IDLE

; 受け取って DE からの場所に書き、CRC を進める
; 入力: A = 個数、DE = 書く場所、HL = CRC
; 出力: HL = CRC、CY = 1 なら約1秒来なかった（A, BC を壊す）
; 1バイトあたり約150クロック（125000bps の1バイトは 320 クロック。前は SIO_GETB と CRC_BYTE を呼んで約250 で、
; ティックの割込みが入ると取りこぼすことがあった）。SIO にまだなければ SIO_GETB で待つ（置き場も見る）
X_GETN:
        LD (X_N),A
X_GETN_1:
        LD BC,IO_SIO_AC
        IN A,(C)
        RRCA
        JR NC,X_GETN_W
        DEC C
        IN A,(C)
X_GETN_2:
        LD (DE),A
        INC DE
        XOR H               ; ここから CRC_BYTE と同じ
        LD C,A
        LD B,CRC_TBL/256
        LD A,(BC)
        XOR L
        LD H,A
        INC B
        LD A,(BC)
        LD L,A
        LD A,(X_N)
        DEC A
        LD (X_N),A
        JR NZ,X_GETN_1
        OR A
        RET
X_GETN_W:
        CALL SIO_GETB
        RET C
        JR X_GETN_2

; 最後の2バイト（チェックサム）を受け取り、HL と比べる
; 出力: CY = 1 なら来なかった。Z = 1 なら合っている
X_GETCRC:
        CALL SIO_GETB
        RET C
        LD E,A
        CALL SIO_GETB
        RET C
        LD D,A
        LD A,H
        XOR D
        LD B,A
        LD A,L
        XOR E
        OR B                ; CY = 0
        RET

; W が使えるか：曲がある（PC から受け取った曲でも、HDD から読んだ曲でも、W で保存したあとでも。
; 前は PC から受け取った曲だけで、HDD の別の場所に保存し直せなかった）。使えなければ CY = 1（A を壊す）
X_CANW:
        LD A,(X_SONGOK)
        OR A
        RET NZ
        SCF
        RET
; U が使えるか：曲がある（PC から受け取った曲でも HDD から読んだ曲でも）、さらに PCM（PCM1 か PCM2）が
; 1つ以上ある。使えなければ CY = 1（A を壊す）
X_CANU:
        LD A,(X_PNAME)      ; 名前（PC から送った「X1用のファイル名」か、HDD から読んだ .P21 の名前）がある
        CP ' '
        SCF
        RET Z
        CALL SV_HAS1        ; PCM1 か PCM2 を受け取っている（曲はなくてよい）
        RET NZ
        CALL SV_HAS2
        RET NZ
        SCF
        RET

; ---- 表示 ----
; 演奏の状態（PLAY など）は 10行目に出す（DE は使わない）
X_PRSTATE:
        JP SCR_STATUS

; A（0〜99）を10進2桁
X_PRDEC2:
        LD B,'0'-1
X_PRDEC2_1:
        INC B
        SUB 10
        JR NC,X_PRDEC2_1
        ADD A,10+'0'
        PUSH AF
        LD A,B
        CALL X_PRCHR
        POP AF
        JP X_PRCHR

; HL から B 文字
X_PRN:
        LD A,(HL)
        CALL X_PRCHR
        INC HL
        DJNZ X_PRN
        RET

; ---- 24行目：メッセージ ----
; 改行（0AH）の後に書くと、その行を消してから書き始める（0DH は無視）。画面の他の部分の書く位置と色は保つ
; DE = '$' で終わる文字列
; 受信のエラーのメッセージ DE を出す。SIO が取りこぼしていたら（RR1 の bit5。受信の始まりで消している）、
; 行の終わりの前に「 OVERRUN」を付ける（取りこぼしか、信号の化けかを見分けるため）
X_PRERR:
        LD A,(DE)
        INC DE
        CP 0DH
        JR Z,X_PRERR_2
        CALL X_PRCHR
        JR X_PRERR
X_PRERR_2:
        CALL SIO_RR1
        AND 20H
        JR Z,X_PRERR_3
        LD DE,X_MSG_OVR
        CALL X_PRSTR
X_PRERR_3:
        JP X_CRLF

X_PRSTR:
        PUSH AF
        PUSH DE
X_PRSTR_1:
        LD A,(DE)
        INC DE
        CP '$'
        JR Z,X_PRSTR_9
        CALL X_PRCHR
        JR X_PRSTR_1
X_PRSTR_9:
        POP DE
        POP AF
        RET

X_CRLF:
        PUSH AF
        LD A,1
        LD (X_NEWMSG),A
        POP AF
        RET

; A = 1文字（レジスタは保つ）
X_PRCHR:
        CP 0DH
        RET Z
        CP 0AH
        JR Z,X_CRLF
        PUSH AF
        PUSH BC
        PUSH DE
        PUSH HL
        LD C,A
        LD HL,(SCR_CUR)
        PUSH HL
        LD A,(SCR_ATTR)
        PUSH AF
        LD A,SCR_WHITE
        LD (SCR_ATTR),A
        LD A,(X_NEWMSG)
        OR A
        JR Z,X_PRCHR_1
        XOR A
        LD (X_NEWMSG),A
        LD D,SCR_MSGROW
        CALL SCR_CLRROW
        LD HL,(SCR_CUR)
        LD (X_MCUR),HL
X_PRCHR_1:
        LD HL,(X_MCUR)
        LD (SCR_CUR),HL
        LD DE,SCR_MSGROW*SCR_W+SCR_W
        OR A
        SBC HL,DE
        JR NC,X_PRCHR_2     ; 行の終わりより後ろは書かない
        LD A,C
        CALL SCR_CHR
        LD HL,(SCR_CUR)
        LD (X_MCUR),HL
X_PRCHR_2:
        POP AF
        LD (SCR_ATTR),A
        POP HL
        LD (SCR_CUR),HL
        POP HL
        POP DE
        POP BC
        POP AF
        RET

; A:HL を16進6桁
X_PRHEX24:
        CALL X_PRHEX8
        LD A,H
        CALL X_PRHEX8
        LD A,L
; A を16進2桁
X_PRHEX8:
        PUSH AF
        RRCA
        RRCA
        RRCA
        RRCA
        CALL X_PRNIB
        POP AF
X_PRNIB:
        PUSH AF
        AND 0FH
        ADD A,90H
        DAA
        ADC A,40H
        DAA
        CALL X_PRCHR
        POP AF
        RET

; ---- 文字列 ----
        INCLUDE "VERSION.ASM"    ; X_MSG_TITLE：1行目に出す、作った日時と X21PLAY.COM の大きさ（build.bat が作る）
X_MSG_RXPCM2:   DB 'RECEIVING PCM2 $'
X_MSG_HELP:     DB 'WAITING FOR DATA FROM PC.$'
X_MSG_PLAY:     DB 'PLAY  $'
X_MSG_STOP:     DB 'STOP  $'
X_MSG_PAUSE:    DB 'PAUSE $'
X_MSG_END:      DB 'END   $'
X_MSG_NOSONG:   DB 'NO SONG DATA',0DH,0AH,'$'
X_MSG_RXSONG:   DB 'RECEIVING SONG...$'
X_MSG_RXPCM:    DB 'RECEIVING PCM1 $'
X_MSG_RXPROG:   DB 'RECEIVING PROGRAM...$'
X_MSG_RXFILE:   DB 'RECEIVING FILE...$'
X_MSG_BADFILE:  DB 'RX ERROR: BAD FILE',0DH,0AH,'$'
X_MSG_DOTS:     DB '...$'
X_MSG_PROG:     DB 'PROGRAM OK. RESTARTING... (SEND PCM AND SONG AGAIN)',0DH,0AH,'$'
X_MSG_BADPROG:  DB 'RX ERROR: BAD PROGRAM',0DH,0AH,'$'
X_MSG_SCRON:    DB 'SCREEN UPDATE ON',0DH,0AH,'$'
X_MSG_SCROFF:   DB 'SCREEN UPDATE OFF (Q:ON)',0DH,0AH,'$'
X_MSG_B62:      DB 'BAUD=62500',0DH,0AH,'$'
X_MSG_B125:     DB 'BAUD=125000',0DH,0AH,'$'
X_MSG_EXIT:     DB 'EXIT? (Y/N)$'
X_MSG_EXPAND:   DB 'EXPANDING...',0DH,0AH,'$'
X_MSG_SONGOK:   DB 'SONG OK LEN=$'
X_MSG_ZX0:      DB ' ZX0$'
X_MSG_LOOP:     DB ' LOOP$'
X_MSG_NOLOOP:   DB ' NO LOOP$'
X_MSG_PCM:      DB 'PCM1 $'
X_MSG_PCM2:     DB 'PCM2 $'
X_MSG_OK:       DB ' OK',0DH,0AH,'$'
X_MSG_PCLR:     DB 'PCM CLEARED',0DH,0AH,'$'
X_MSG_TIMEOUT:  DB 'RX ERROR: STOPPED (TIMEOUT)',0DH,0AH,'$'
X_MSG_CRCNG:    DB 'RX ERROR: CHECKSUM',0DH,0AH,'$'
X_MSG_OVR:      DB ' OVERRUN$'      ; X_PRERR
X_MSG_EMMNG:    DB 'RX ERROR: EMM READBACK',0DH,0AH,'$'
X_MSG_GRAMNG:   DB 'RX ERROR: GRAM READBACK',0DH,0AH,'$'
X_MSG_BADTYPE:  DB 'RX ERROR: BAD TYPE',0DH,0AH,'$'
X_MSG_BADHDR:   DB 'RX ERROR: BAD SONG HEADER',0DH,0AH,'$'
X_MSG_BADPCM:   DB 'RX ERROR: BAD PCM HEADER',0DH,0AH,'$'
X_MSG_EXPNG:    DB 'ERROR: EXPAND FAILED',0DH,0AH,'$'
X_MAGIC_T:      DB 'X21T'
X_MAGIC_S:      DB 'X21S'

; ---- 作業領域 ----
X_SAVE0:    DW 0
X_SAVE3:    DW 0
X_LIMIT:    DW 0
X_NEWMSG:   DB 1            ; 1：次のメッセージは 24行目を消してから
X_MCUR:     DW 0            ; メッセージを書く位置
X_PAGE:     DB 0,0          ; PCM1・PCM2 の一覧の表示中のページ（この順に並べておく）
X_PSEL:     DB 0            ; 選んでいる PCM（0：PCM1、1：PCM2）
X_TEST:     DB 0            ; 1：PCM TEST 中
X_GUIDE:    DB 0            ; 25行目のキーの案内の形（0〜3。TAB で切り替える）
X_SEL:      DB 0            ; 1：選曲画面
X_INFO:     DB 1            ; 1：次の待機で、キーの案内とファイル名を書き直す
X_PNAME:    DB '        '   ; PCM の名前（U で .P21 に保存するときの名前。PC から送ったものか、HDD から読んだ .P21 の名前）
X_FNAME:    DB '        '   ; 今の曲のファイル名（23行目。PC から受け取った曲は #FILENAME、HDD から読んだ曲は実際の名前）
X_NOSCR:    DB 0            ; 1：画面の書き直しを止めている（9 キー）
X_DIRTY:    DB 1            ; 1：止まっている間でも、次の待機で画面を1回書き直す
X_SPIN:     DW 0            ; 負荷の表示：待機の10ティックの間に回った回数
X_SPINMAX:  DW 0            ; その最大（100% とする）
X_TSLOT:    DB 0
X_P2SLOTS   EQU 24          ; PCM2 のスロットの数の最大（X_P2LENS・X_P2CRCS は 24 個分）
X_P2RT:     DS 2+X_P2SLOTS*2 ; 今の PCM2：周波数の番号、スロットの数（0：まだない）、置き場所の表（始まりと容量。KB。12.11）
PX2_RATE    EQU X_P2RT      ; 2ch目の PCM の周波数の番号
X_P2MAX     EQU X_P2RT+1    ; 2ch目の PCM のスロットの数（0：まだ受け取っていない）
X_P2NEW:    DS 2+X_P2SLOTS*2 ; 受け取り中のもの（同じ並び）
X_P2SH:     DS 7            ; 受け取り中のスロット番号、ノート番号、長さ（3）、チェックサム（2）
X_P2I:      DB 0
X_P2PORT:   DW 0
X_N2S1:     DS 128          ; PCM1 のノート番号 → スロット（$FF：ない。X_N2SBUILD）
X_N2S2:     DS 128          ; PCM2 のノート番号 → スロット（X_N2S1 の続きに置くこと）
X_SIODIV:   DB 2            ; CTC ch1 の定数（2：62500bps、1：125000bps）。起動したときは 62500bps
X_MODE:     DB 0            ; 0：停止、1：演奏中、2：一時停止
X_SONGOK:   DB 0            ; 1：曲データを受け取った
X_STARTT:   DS 3            ; 開始位置（ティック）
X_TMP:      DS 3
X_N:        DB 0
X_CNTH:     DB 0
X_RLEN:     DS 3            ; X_RECVBANK の残りのバイト数
X_TYPE:     DB 0            ; 種類と長さは続けて置く（X_GETN で4バイト読む）
X_LEN:      DS 3
X_B2BN:     DW 0
X_HASCOPY:  DB 0            ; 1：圧縮した本体の写しがバンクRAM の X_DST に残っている
X_DST:      DS 3            ; 本体を置く場所（曲データの中の位置）
X_RBANK:    DB 0
X_RPTR:     DW 0
X_SRC:      DW 0
X_REM:      DS 3
X_BLEN:     DW 0
X_OEND:     DS 3            ; 展開先の終わり（曲データの中の位置）
X_PHDR:     DS 9            ; PCM の本体の先頭9バイト（名前はなくした）
X_P_RATE    EQU X_PHDR+0
X_P_MAX     EQU X_PHDR+1
X_P_SLOT    EQU X_PHDR+2
X_P_NOTE    EQU X_PHDR+3
X_P_LEN     EQU X_PHDR+4
X_P_CRC     EQU X_PHDR+7
X_END:

; ==== 低い番地の部分（$0200〜）====
; $0000〜$7FFF は、ティック割込み・受信・展開・早送りと巻き戻しの間だけバンクRAM の窓になる。
; ここには、割込みの外で、窓がメインRAM のときだけ動くコードとデータを置く（割込みから使うものは置かない）。
; 先頭の4バイトは、この部分の長さと、高い番地の部分の長さ（起動部分 X21PLAY_L.ASM と、プログラムの受け取りが使う）。
X_LOW       EQU 0200H
        ORG X_LOW
        DW LO_END-X_LOW
        DW X_END-8000H

        INCLUDE "SCREEN.ASM"
        INCLUDE "SELECT.ASM"
        INCLUDE "SAVE.ASM"
        INCLUDE "PROG.ASM"
        INCLUDE "KEY.ASM"
LO_KEEP:                    ; ここから後ろは、ジングルを鳴らしたあとは使わない
        INCLUDE "JINGLE.ASM"
LO_END:

; 低い番地の部分の後ろに置く作業領域（X21PLAY.BIN には入れない。$8000 より前で終わること）。ジングルの上に重ねる
SEL_DIRS    EQU LO_KEEP                 ; 選曲画面のフォルダ（255 × 13：名前と拡張子11文字、クラスタ番号2バイト）
SEL_FILES   EQU SEL_DIRS+255*13         ; 選曲画面の曲と PCM のファイル（255 × 8：名前）
SEL_FTYPE   EQU SEL_FILES+255*8         ; 選曲画面の曲の種類（255 × 1。0：X21、1：N1X、2：N2X）
SEL_PATH    EQU SEL_FTYPE+255           ; 開いているフォルダのパス（SEL_PATHMAX 文字まで）
SEL_DTA     EQU SEL_PATH+SEL_PATHMAX    ; ファイル検索の結果（ドライブ番号とディレクトリエントリ。33バイト）
SEL_FCB     EQU SEL_DTA+40              ; ファイル検索の FCB（37バイト）
SEL_NDXT    EQU SEL_FCB+40              ; NDX の先頭部分と表（16 ＋ 64 × 17）
SEL_FINFO   EQU SEL_NDXT+16+64*17       ; 選曲画面の曲の大きさと更新した日時（255 × 8：大きさ4、時刻2、年月日2）
SEL_DINFO   EQU SEL_FINFO+255*8         ; 選曲画面のフォルダの更新した日時（255 × 4：時刻2、年月日2）
LO_BUFEND   EQU SEL_DINFO+255*4
