; KEY.ASM - キーの処理、演奏・停止・一時停止・早送り・巻き戻し・フェードアウトの始まり
; 低い番地の部分。割込みの外で、窓がメインRAM のときだけ動く

; ---- キー ----
; PCM TEST 中は、案内にあるキー（0〜7、Z、↑↓、T、ESC）だけが効く
X_KEY:
        CP 'a'
        JR C,X_KEY_1
        CP 'z'+1
        JR NC,X_KEY_1
        SUB 20H
X_KEY_1:
        LD B,A
        LD A,(X_SEL)        ; 選曲画面のキー
        OR A
        LD A,B
        JP NZ,SEL_KEY
        CP 1BH
        JP Z,X_K_ESC
        CP 1EH              ; ↑
        JP Z,X_K_PGUP
        CP 1FH              ; ↓
        JP Z,X_K_PGDN
        CP 'Z'
        JP Z,X_K_PSEL
        CP 'T'
        JP Z,X_K_TEST
        LD B,A
        LD A,(X_TEST)
        OR A
        LD A,B
        JR Z,X_KEY_2
        SUB '0'
        CP 8
        JP C,X_K_TESTPLAY
        RET
X_KEY_2:
        CP 09H              ; TAB
        JP Z,X_K_TAB
        CP ' '
        JP Z,X_K_SPACE
        CP 1CH              ; →
        JP Z,X_K_FF
        CP 1DH              ; ←
        JP Z,X_K_RW
        ; ミュート：1〜8＝FM1〜8、A〜H＝FM9〜16、I〜K＝SSG1〜3、9＝PCM1、0＝PCM2
        CP '0'
        JP Z,X_K_PCM2
        CP '9'
        JP Z,X_K_PCM
        CP '1'
        JR C,X_KEY_UNK
        CP '9'
        JR C,X_KEY_FM1
        CP 'A'
        JR C,X_KEY_UNK
        CP 'I'
        JR C,X_KEY_FM2
        CP 'L'
        JP C,X_K_SSG
        CP 'O'
        JP Z,X_K_FADE
        CP 'P'
        JP Z,X_K_PAUSE
        CP 'Q'
        JP Z,X_K_NOSCR
        CP 'V'
        JP Z,X_K_INV
        CP 'X'
        JP Z,X_K_CLR
        CP 'Y'
        JP Z,X_K_SPEED
        CP 'S'
        JP Z,SEL_ENTER
        CP 'W'
        JP Z,SV_W
        CP 'U'
        JP Z,SV_U
X_KEY_UNK:
        RET
X_KEY_FM1:
        SUB '1'
        JP X_K_FM
X_KEY_FM2:
        SUB 'A'-8
        JP X_K_FM

; SPACE：停止中なら演奏開始、演奏中・一時停止中なら停止して開始位置に戻る
X_K_SPACE:
        CALL X_CHKSONG
        RET C
        LD A,(X_MODE)
        CP 2                ; 一時停止中は再開する（P と同じ）
        JP Z,X_PLAY
        OR A
        JR NZ,X_STOP
        LD A,(ENG_END)
        OR A
        CALL NZ,X_TOSTART
        JP X_PLAY
; 演奏を止めて開始位置に戻る
X_STOP:
        CALL X_HALT
        CALL X_TOSTART
        XOR A
        LD (X_MODE),A
        LD DE,X_MSG_STOP
        JP X_PRSTATE

; P：一時停止／再開
X_K_PAUSE:
        LD A,(X_MODE)
        CP 1
        JR Z,X_K_PAUSE_1
        CP 2
        RET NZ
        JP X_PLAY
X_K_PAUSE_1:
        CALL X_HALT
        LD A,2
        LD (X_MODE),A
        LD DE,X_MSG_PAUSE
        JP X_PRSTATE

; O：フェードアウト。演奏中だけ。下げている間にもう一度押しても何もしない。
; 停止・一時停止・早送り・巻き戻しをすると、やめて元の音量に戻る（X_HALT）
X_K_FADE:
        LD A,(X_MODE)
        DEC A
        RET NZ
        LD A,(ENG_FDON)
        OR A
        RET NZ
        CALL FD_CLEAR
        INC A
        LD (ENG_FDON),A
        RET

; →：10秒（2003ティック）進む。ループする曲で終わりを越えたら、ループ本体の中の続きの位置へ
X_K_FF:
        CALL X_CHKSONG
        RET C
        LD A,(ENG_END)
        OR A
        RET NZ
        CALL X_PAUSEFORMOVE
        LD HL,(ENG_TICKS)
        LD A,(ENG_TICKS+2)
        LD DE,2003
        ADD HL,DE
        ADC A,0
        LD (ENG_TARGET),HL
        LD (ENG_TARGET+2),A
        LD A,(ENG_HDR+5)
        AND 2
        JR Z,X_K_FF_9
        ; 総再生時間を越えたら、ループ本体の長さを引く
        LD HL,(ENG_TOTAL)
        LD DE,(ENG_LOOPT)
        OR A
        SBC HL,DE
        LD (X_TMP),HL
        LD A,(ENG_LOOPT+2)
        LD E,A
        LD A,(ENG_TOTAL+2)
        SBC A,E
        LD (X_TMP+2),A
X_K_FF_1:
        LD HL,(ENG_TARGET)
        LD DE,(ENG_TOTAL)
        OR A
        SBC HL,DE
        LD A,(ENG_TOTAL+2)
        LD E,A
        LD A,(ENG_TARGET+2)
        SBC A,E
        JR C,X_K_FF_9
        LD HL,(ENG_TARGET)
        LD DE,(X_TMP)
        OR A
        SBC HL,DE
        LD (ENG_TARGET),HL
        LD A,(X_TMP+2)
        LD E,A
        LD A,(ENG_TARGET+2)
        SBC A,E
        LD (ENG_TARGET+2),A
        JR X_K_FF_1
X_K_FF_9:
        CALL ENG_GOTO
        JR X_AFTERMOVE

; ←：5秒（1002ティック）戻る（手前の印か曲の先頭から読み直す）。開始位置（CC110）より前には戻らない
; （時間の表示を開始位置から数えるため）
X_K_RW:
        CALL X_CHKSONG
        RET C
        CALL X_PAUSEFORMOVE
        LD HL,(ENG_TICKS)
        LD A,(ENG_TICKS+2)
        LD DE,1002
        OR A
        SBC HL,DE
        SBC A,0
        JR C,X_K_RW_0
        LD C,A              ; C:HL が開始位置より前か
        PUSH HL
        LD DE,(X_STARTT)
        OR A
        SBC HL,DE
        LD A,(X_STARTT+2)
        LD E,A
        LD A,C
        SBC A,E
        POP HL
        LD A,C
        JR NC,X_K_RW_1
X_K_RW_0:
        LD HL,(X_STARTT)
        LD A,(X_STARTT+2)
X_K_RW_1:
        LD (ENG_TARGET),HL
        LD (ENG_TARGET+2),A
        CALL ENG_GOTO
; 移動のあと：演奏中だったら、影を書いて続きから鳴らす
X_AFTERMOVE:
        XOR A
        LD (ENG_EVENT),A
        LD A,(X_MODE)
        CP 1
        JR NZ,X_AFTERMOVE_1
        LD A,(ENG_END)
        OR A
        JP Z,X_PLAY
        XOR A               ; 終わりで止まる
        LD (X_MODE),A
        LD DE,X_MSG_END
        JP X_PRSTATE
X_AFTERMOVE_1:
        LD DE,X_MSG_STOP
        CP 2
        JR NZ,X_AFTERMOVE_2
        LD DE,X_MSG_PAUSE
X_AFTERMOVE_2:
        JP X_PRSTATE

; 演奏中なら音を止める（X_MODE は変えない）
X_PAUSEFORMOVE:
        LD A,(X_MODE)
        CP 1
        RET NZ
; 演奏を止めて音を消す
X_HALT:
        XOR A
        LD (ENG_STATE),A
        CALL FD_CLEAR
        JP ENG_SILENCE

; 影を書いて、今の位置から鳴らす
X_PLAY:
        CALL PCM_TBLINIT    ; 音量の段の表（読み込みなどで展開用のバッファを使ったら作り直す）
        CALL FD_CLEAR       ; フェードアウトの途中で曲が終わったとき
        CALL ENG_FLUSH
        ; 最初のティックはここで処理してから、ティック割込みに任せる（音色の設定などで書き込みが多く、割込みで
        ; 処理すると遅れが積もって、そのあと追いつくときに演奏の出だしが急いで聞こえるため）。
        ; 処理している間に過ぎたティックは数えておき（ENG_STATE 2）、あとで進める（前は数えずに捨てていた。
        ; 最初のティックの音は処理の途中で鳴り始めるので、残りの処理にかかった時間だけ2つ目からの音が遅れ、出だしがもたついた。
        ; PCM を3つ鳴らすと割込みが重く、この処理がゆっくり進むので目立った。実機のある曲で約24ms）
        XOR A
        LD (ENG_PEND),A
        LD A,2
        LD (ENG_STATE),A
        ; 最初のティックは割込みを止めて処理する。PCM は処理の始めの方で鳴らし始め、FM のキーオンは終わりの方で
        ; 書くので、PCM の割込みが動いたままだと（3つ鳴ると CPU のほとんどを使う）残りの処理がとても遅くなり、FM が遅れて
        ; 鳴り始めた（ある曲で、12.5kHz で約54ms。15.6kHz では実機で FM が明らかに遅れた）。止めておけば PCM は
        ; 処理が終わってから鳴り始め、FM とほぼ一緒になる（PX_START はメインの処理からなら割込みを止めたままにする）
        DI
        CALL ENG_STEP
        XOR A
        LD (ENG_IMAX),A     ; 負荷の表示の最大と消えた数は、演奏を始めるたびに0に戻す
        LD (ENG_ILOST),A
        LD (ENG_LAGMAX),A
        LD (ENG_PMOK),A     ; PCM の割込みの取りこぼしも（約1秒ごとの区切りのいちばん大きいものも）
        LD (SCR_PMMOK),A
        LD (ENG_PWN),A
        LD HL,0
        LD (SCR_PMMX),HL
        LD HL,ENG_PMT
        LD B,6
X_PLAY_0:
        LD (HL),A
        INC HL
        DJNZ X_PLAY_0
        LD HL,ENG_PWT
        LD B,4
X_PLAY_1:
        LD (HL),A
        INC HL
        DJNZ X_PLAY_1
        LD A,1
        LD (X_MODE),A
        LD (ENG_STATE),A
        LD (ENG_ISKIP),A    ; 最初のティックを処理する間に待たせたティックの遅れは、負荷の表示（INT）に入れない
        EI                  ; 演奏中にしてから許す（15.6kHz で PCM を3つ鳴らすと、許したあとのメインの処理はほとんど進まない）
        LD DE,X_MSG_PLAY
        JP X_PRSTATE

; 開始位置（CC110。なければ先頭）へ
X_TOSTART:
        LD HL,(X_STARTT)
        LD (ENG_TARGET),HL
        LD A,(X_STARTT+2)
        LD (ENG_TARGET+2),A
        CALL ENG_GOTO
        XOR A
        LD (ENG_EVENT),A
        RET

; 曲データを受け取っていなければ CY = 1
X_CHKSONG:
        LD A,(X_SONGOK)
        OR A
        RET NZ
        LD DE,X_MSG_NOSONG
        CALL X_PRSTR
        SCF
        RET

