; CRC.ASM - CRC-16/CCITT-FALSE（多項式$1021、初期値$FFFF）
;
; 使う側で CRC_TBL（256の倍数の番地、512バイト）を決めておくこと。
; CRC_TBL+$000〜$0FF が上位バイトの表、CRC_TBL+$100〜$1FF が下位バイトの表。

; 表を作る
CRC_INIT:
        LD C,0
CRC_INIT_1:
        LD H,C
        LD L,0
        LD B,8
CRC_INIT_2:
        ADD HL,HL
        JR NC,CRC_INIT_3
        LD A,H
        XOR 10H
        LD H,A
        LD A,L
        XOR 21H
        LD L,A
CRC_INIT_3:
        DJNZ CRC_INIT_2
        LD D,CRC_TBL/256
        LD E,C
        LD A,H
        LD (DE),A
        INC D
        LD A,L
        LD (DE),A
        INC C
        JR NZ,CRC_INIT_1
        RET

; 1バイト分進める
; 入力: A = データ、HL = CRC
; 出力: HL = 新しい CRC、CY = 0（A, BC を壊す）
CRC_BYTE:
        XOR H
        LD C,A
        LD B,CRC_TBL/256
        LD A,(BC)
        XOR L
        LD H,A
        INC B
        LD A,(BC)
        LD L,A
        RET

; EMM の中身から CRC を求める（EMM のアドレスは先に決めておく）
; 入力: HL = CRC、A = 長さの上位、DE = 長さの下位
; 出力: HL = CRC（A, BC, DE を壊す）
CRC_EMM:
        LD (CRC_CNTH),A
        JR CRC_EMM_CHK
CRC_EMM_1:
        LD BC,IO_EMM_D
        IN A,(C)
        CALL CRC_BYTE
        DEC DE
CRC_EMM_CHK:
        LD A,D
        OR E
        JR NZ,CRC_EMM_1
        LD A,(CRC_CNTH)
        OR A
        RET Z
        DEC A
        LD (CRC_CNTH),A
        JR CRC_EMM_1

CRC_CNTH:   DB 0
