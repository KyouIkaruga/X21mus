; X21PLAY_L.ASM - X21PLAY.COM の起動部分
;
; LSX-Dodgers は .COM を $0100 に読み込む。$0200 からは X21PLAY.BIN（低い番地の部分、続けて高い番地の部分）が並ぶ。
; 低い番地の部分は $0200 で動くように作ってあるので、読み込んだ場所のまま使う。高い番地の部分を $8000 へ写して飛ぶ。
; X21PLAY.BIN の先頭の4バイトは、低い番地の部分の長さと、高い番地の部分の長さ（X21PLAY.ASM の終わり）。
; 写す元と先が重なることがあるので、後ろから写す（先の方が番地が大きいので、後ろからなら壊さない）。

        ORG 100H

        LD HL,(0200H)       ; 低い番地の部分の長さ
        LD BC,(0202H)       ; 高い番地の部分の長さ
        LD DE,0200H-1
        ADD HL,DE
        ADD HL,BC           ; 写す元の終わり
        PUSH HL
        LD HL,8000H-1
        ADD HL,BC
        EX DE,HL            ; 写す先の終わり
        POP HL
        LDDR
        JP 8000H

        DS 200H-$
        INCBIN "X21PLAY.BIN"
