; X1IO.ASM - X1 turbo Z3 の入出力ポートと、LSX-Dodgers の番地
;
; X1 の入出力は16bitアドレスなので、OUT (C),r / IN r,(C) で BC にポート番号を入れて使う。

IO_EMM_L    EQU 0D00H       ; EMM アドレス下位
IO_EMM_M    EQU 0D01H       ; EMM アドレス中位
IO_EMM_H    EQU 0D02H       ; EMM アドレス上位
IO_EMM_D    EQU 0D03H       ; EMM データ（読み書きごとにアドレス+1）

IO_LPT      EQU 1A00H       ; 8255 ポートA（LPTDAC。8bit符号なし、$80が中心）

IO_SIO_AD   EQU 1F90H       ; SIO チャンネルA データ
IO_SIO_AC   EQU 1F91H       ; SIO チャンネルA 制御

IO_CTC0     EQU 1FA0H       ; CTC ch0（PCM）
IO_CTC1     EQU 1FA1H       ; CTC ch1（SIO チャンネルA のクロック）
IO_CTC2     EQU 1FA2H       ; CTC ch2（負荷の表示の時計。割込みは使わない）
IO_MULTI    EQU 1FB0H       ; turbo Z の多色モード（$80 を書いている間だけテキストパレットを書ける）
IO_TPAL1    EQU 1FB9H       ; テキストパレットの色1（〜$1FBF が色7。GGRRBB の各2ビット）
IO_CTC3     EQU 1FA3H       ; CTC ch3（200Hz ティック）

; LSX-Dodgers
BDOS        EQU 0005H
VEC_CTC0    EQU 0EEC0H      ; CTC ch0 の割込みベクタ（I=$EE）
VEC_CTC3    EQU 0EEC6H      ; CTC ch3 の割込みベクタ

IO_BANK     EQU 0B00H       ; バンクRAM（0〜15 で $0000〜$7FFF に出す、$10 でメインRAM）
IO_OPM1     EQU 0701H       ; YM2151 #1（データとステータス。アドレスは $0700）
IO_OPM2     EQU 0709H       ; YM2151 #2（拡張モードの FM 音源ボード。アドレスは $0708）
IO_PSGR     EQU 1C00H       ; PSG レジスタ番号
IO_PSGD     EQU 1B00H       ; PSG データ
