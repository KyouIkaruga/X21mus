; SIO.ASM - シリアル受信（SIO チャンネルA、割込みを使わず読みに行く方式）
;
; 使う側で用意するもの：
;   CRC_TBL   CRC.ASM の表
; 62500bps（標準）：CTC ch1 の定数2（2MHz ÷ 2 ÷ 16）。125000bps：定数1（任意。Y キーで選ぶ）。
; 受信が止まったかどうかは、待っている間の回数で判定する（割込みを止めて受信しても使えるように）。
;
; RTS を下げても、PC はすぐには止まらず、何バイトか届く。そのとき SIO にまだ読んでいないバイトがたまっていると、
; FIFO（3バイト）があふれる（125000bps で、曲の頭の部分などを取りこぼしていた原因）。
; そこで、RTS を下げたら、届かなくなるまで読んで置き場（SIO_PBUF、16バイト）にためる。置き場にバイトがある間は
; RTS を立てない（立てたいときは SIO_WANTON に控える）ので、SIO に新しいバイトは来ない。受け取る処理は、
; SIO にバイトがないとき（待ち始め）に1回だけ置き場を見る（SIO_POP）。置き場にバイトがある間は RTS が下がっていて
; SIO に新しいバイトは来ないので、待っている途中で置き場が増えることはない。置き場が空になったら、控えていれば RTS を立てる

; 初期化（割込みは禁止してから呼ぶ）。RTS は立てる。置き場は空にする
; 入力: A = CTC ch1 の定数（1：125000bps、2：62500bps）
SIO_INIT:
        PUSH AF
        XOR A
        LD (SIO_PCNT),A
        LD (SIO_PRD),A
        LD (SIO_WANTON),A
        LD A,0EAH
        LD (SIO_RTSST),A
        POP AF
        LD BC,IO_CTC1
        LD E,57H            ; 割込みなし、カウンタ、立ち上がり、定数が続く
        OUT (C),E
        OUT (C),A
        LD BC,IO_SIO_AC
        LD HL,SIO_INITTBL
        LD E,SIO_INITEND-SIO_INITTBL
SIO_INIT_1:
        LD A,(HL)
        OUT (C),A
        INC HL
        DEC E
        JR NZ,SIO_INIT_1
        RET

; LSX-Dodgers の初期設定（9600bps）に戻す（割込みは禁止してから呼ぶ）
SIO_LSXINIT:
        LD BC,IO_CTC1
        LD A,47H
        OUT (C),A
        LD A,13
        OUT (C),A
        LD BC,IO_SIO_AC
        LD HL,SIO_LSXTBL
        LD E,SIO_LSXEND-SIO_LSXTBL
        JR SIO_INIT_1

SIO_LSXTBL:
        DB 18H,01H,00H,02H,00H,03H,0C1H,04H,44H,05H,0E8H
SIO_LSXEND:

SIO_INITTBL:
        DB 18H              ; チャンネルリセット
        DB 04H,44H          ; WR4：クロック×16、ストップ1、パリティなし
        DB 03H,0C1H         ; WR3：受信8bit、受信する
        DB 05H,0EAH         ; WR5：DTR、送信8bit、送信する、RTS
        DB 01H,00H          ; WR1：割込みなし
SIO_INITEND:

; RTS を立てる（PC が送ってよい）。置き場にバイトがあれば、立てずに控える（上の説明）。A・F を壊す
SIO_RTS_ON:
        LD A,(SIO_PCNT)
        OR A
        JR Z,SIO_RAISE
        LD A,1
        LD (SIO_WANTON),A
        RET
SIO_RAISE:
        XOR A
        LD (SIO_WANTON),A
        LD A,0EAH
SIO_RTS_1:
        PUSH BC
        LD BC,IO_SIO_AC
        PUSH AF
        LD A,05H
        OUT (C),A
        POP AF
        OUT (C),A
        LD (SIO_RTSST),A
        POP BC
        RET

; RTS を下げる（PC は送るのを待つ）。立っていたときは、そのあと届かなくなるまで（約1.4ms 来なくなるまで）読んで
; 置き場にためる。A・F を壊す
SIO_RTS_OFF:
        XOR A
        LD (SIO_WANTON),A
        LD A,(SIO_RTSST)
        AND 02H
        LD A,0E8H
        JR Z,SIO_RTS_1      ; もう下げてある
        CALL SIO_RTS_1
        PUSH BC
        PUSH DE
        PUSH HL
        LD BC,IO_SIO_AC
SIO_RO_0:
        LD E,128            ; 128回 × 44クロック ≒ 5600クロック（62500bps で約9バイト分）
SIO_RO_1:
        IN A,(C)
        RRCA
        JR C,SIO_RO_2
        DEC E
        JR NZ,SIO_RO_1
        POP HL
        POP DE
        POP BC
        RET
SIO_RO_2:
        DEC C
        IN A,(C)
        INC C
        LD D,A
        LD A,(SIO_PCNT)
        CP 16
        JR NC,SIO_RO_0      ; 置き場がいっぱい（起きないはず。捨てるので、チェックサムが合わなくなる）
        LD HL,SIO_PRD
        ADD A,(HL)
        AND 0FH
        LD L,A
        LD H,0
        PUSH DE
        LD DE,SIO_PBUF
        ADD HL,DE
        POP DE
        LD (HL),D
        LD HL,SIO_PCNT
        INC (HL)
        JR SIO_RO_0

; 置き場から1バイト取り出す。CY = 1 なら A に取り出した。CY = 0 なら空（A を壊す）。BC・DE・HL は保つ。
; 空になったら、RTS を立てるように控えていれば立てる
SIO_POP:
        LD A,(SIO_PCNT)
        OR A
        RET Z
        PUSH BC
        PUSH HL
        DEC A
        LD (SIO_PCNT),A
        LD A,(SIO_PRD)
        LD C,A
        INC A
        AND 0FH
        LD (SIO_PRD),A
        LD B,0
        LD HL,SIO_PBUF
        ADD HL,BC
        LD A,(SIO_PCNT)
        OR A
        JR NZ,SIO_POP_1
        LD A,(SIO_WANTON)
        OR A
        CALL NZ,SIO_RAISE
SIO_POP_1:
        LD A,(HL)
        POP HL
        POP BC
        SCF
        RET

; エラーの印を消す
SIO_ERRRST:
        LD BC,IO_SIO_AC
        LD A,30H
        OUT (C),A
        RET

; RR1 を読む（bit5：オーバーラン）
SIO_RR1:
        LD BC,IO_SIO_AC
        LD A,01H
        OUT (C),A
        IN A,(C)
        RET

; 1バイト受け取る（SIO になければ置き場から）
; 出力: A = 受け取ったバイト。CY = 1 なら約1秒来なかった（BC, DE, HL は保つ）
SIO_GETB:
        PUSH BC
        PUSH DE
        LD DE,0             ; 65536回 × 49クロック ≒ 0.8秒
        LD BC,IO_SIO_AC
        IN A,(C)
        RRCA
        JR C,SIO_GETB_2
        CALL SIO_POP        ; 待ち始めに1回だけ、置き場を見る
        JR C,SIO_GETB_3
SIO_GETB_1:
        IN A,(C)
        RRCA
        JR C,SIO_GETB_2
        DEC DE
        LD A,D
        OR E
        JR NZ,SIO_GETB_1
        SCF
        JR SIO_GETB_9
SIO_GETB_2:
        DEC C
        IN A,(C)
SIO_GETB_3:
        OR A
SIO_GETB_9:
        POP DE
        POP BC
        RET

; 受け取りながら EMM に書き、CRC を進める（EMM のアドレスは先に決めておく）
; 1バイトあたり約180クロック（125000bps の1バイトは320クロック）
; 入力: HL = CRC、A = 長さの上位、DE = 長さの下位
; 出力: HL = CRC。CY = 1 なら約1秒来なかった（A, BC, DE を壊す）
SIO_RECV_EMM:
        LD (SIO_CNTH),A
        JR SIO_RE_CHK
SIO_RE_LOOP:
        XOR A               ; 待つ回数を 32768 に戻す
        LD (SIO_IDLEC),A
        LD A,80H
        LD (SIO_IDLEC+1),A
        LD BC,IO_SIO_AC
SIO_RE_WAIT:
        IN A,(C)
        RRCA
        JR NC,SIO_RE_IDLE
        DEC C
        IN A,(C)
SIO_RE_GOT:
        LD BC,IO_EMM_D
        OUT (C),A
        XOR H               ; ここから CRC_BYTE と同じ
        LD C,A
        LD B,CRC_TBL/256
        LD A,(BC)
        XOR L
        LD H,A
        INC B
        LD A,(BC)
        LD L,A
        DEC DE
SIO_RE_CHK:
        LD A,D
        OR E
        JP NZ,SIO_RE_LOOP
        LD A,(SIO_CNTH)
        OR A
        RET Z
        DEC A
        LD (SIO_CNTH),A
        JP SIO_RE_LOOP

; まだ届いていないとき：待つ回数を減らし、0 になったら打ち切る（32768回 × 約124クロック ≒ 1秒）。
; 待ち始め（待つ回数が 32768 のとき）だけ置き場を見る（上の説明）
SIO_RE_IDLE:
        LD A,(SIO_IDLEC+1)
        CP 80H
        JR NZ,SIO_RE_IDLE_1
        CALL SIO_POP
        JR C,SIO_RE_GOT
SIO_RE_IDLE_1:
        PUSH HL
        LD HL,(SIO_IDLEC)
        DEC HL
        LD (SIO_IDLEC),HL
        LD A,H
        OR L
        POP HL
        JR Z,SIO_RE_TIMEOUT
        LD BC,IO_SIO_AC
        JR SIO_RE_WAIT
SIO_RE_TIMEOUT:
        SCF
        RET

SIO_CNTH:   DB 0
SIO_RTSST:  DB 0EAH         ; 今の WR5（bit1：RTS）
SIO_WANTON: DB 0            ; 置き場が空になったら RTS を立てる
SIO_PCNT:   DB 0            ; 置き場にあるバイトの数
SIO_PRD:    DB 0            ; 置き場の次に取り出す位置（0〜15）
SIO_PBUF:   DS 16           ; 置き場（RTS を下げたあとに届いたバイト）
SIO_IDLEC:  DW 0
