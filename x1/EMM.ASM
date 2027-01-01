; EMM.ASM - EMM（1MB）のアドレス指定

; EMM の読み書きアドレスを決める
; 入力: E:H:L = アドレス（E が上位）
EMM_SETADR:
        PUSH BC
        LD BC,IO_EMM_L
        OUT (C),L
        INC C
        OUT (C),H
        INC C
        OUT (C),E
        POP BC
        RET
