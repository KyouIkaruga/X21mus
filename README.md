# X21mus

X1 turbo Z で鳴らす曲を Windows の PC で作り、X1 に送って鳴らすための道具一式です。
FM 16声（YM2151 が2つ）・SSG 3声・PCM 3声を同時に鳴らします。
X1 がなくても、PC だけで曲を作って聞けます。

<p>
<img src="docs/img/X21Synth.png" width="42%" alt="X21Synth の画面">
<img src="docs/img/X21MAKER.png" width="57%" alt="X21MAKER の画面">
</p>

| 名前 | 場所 | すること |
| --- | --- | --- |
| X21Synth | PC | 曲を作りながら聞くための音源です。X1 で鳴らしたときの音を PC で鳴らします。FM・SSG の音色も作れます |
| X21MAKER | PC | 曲（MIDI）と PCM（WAV）を X1 用のファイルに変え、X1 に送ります |
| X21PLAY | X1 | PC から受け取った曲や、HDD にある曲を鳴らします |

曲は、Domino などの MIDI シーケンサで作ります。

## ダウンロード

[Releases](https://github.com/KyouIkaruga/X21mus/releases/latest) の「Assets」にある `X21mus_v○.○○.zip` をダウンロードしてください。
プログラム・説明書・Domino の音源定義ファイル・音色ファイルのひな形・デモ曲が入っています。「Source code」は、ソースだけです。

## 説明書

- [使い方の説明書](docs/X21mus_MANUAL.pdf)：必要なもの、PC での曲作り、PCM の作り方、X1 での鳴らし方、困ったとき
- [CC の説明書](docs/X21mus_CC.pdf)：MIDI の CC（音量・パン・ビブラートなど）の番号と効き方

## デモ曲

- [Like Power](demo/LIKEPOW)：高校生の頃に、セガの体感ゲームの BGM にあこがれて作った自作曲です。X21mus 用にアレンジしました。
- [青空の疾走](demo/AOZORA)：80年代のアーケードゲームの1面のような、明るくて疾走感のある曲です。AI で作りました。
- [黎明の返歌](demo/REIMEI)：夜明けへ向かって盛り上がっていく、壮大なオーケストラ風の曲です。AI で作りました。

X1 用のファイルのほかに、元の MIDI・音色ファイル・PCM の WAV も入っています。鳴らし方は、それぞれのフォルダの `お読みください.txt` にあります。

## 必要なもの

| すること | 要るもの |
| --- | --- |
| PC で曲を作って聞く | Windows 10・11（64bit）<br>MIDI シーケンサ（[Domino](https://takabosoft.com/domino) など）<br>仮想 MIDI ケーブル2本（[loopMIDI](https://www.tobias-erichsen.de/software/loopmidi.html) など） |
| X1 で鳴らす | X1 turbo Z 以上<br>2つ目の YM2151・EMM 1MB・バンク RAM 512KB<br>プリンタポートに出した値を音にする 8bit の DAC（PCM 用）<br>[LSX-Dodgers](https://github.com/tablacus/LSX-Dodgers) |

くわしくは、使い方の説明書の2章にあります。必要なハードウェア仕様を満たしていても動作を保証するものではありません。

## ソースから作る

### X21MAKER・X21Synth

[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) が要ります。X21Synth には、Visual Studio の「C++ によるデスクトップ開発」も要ります（ymfm を DLL にするため）。

```
dotnet build pc/X21MAKER
dotnet build pc/X21Synth
```

Visual Studio では、`pc/X21mus.slnx` を開くと2つをまとめて扱えます。

### X21PLAY

アセンブラの [PASMO](https://pasmo.speccy.org/) 0.5.4.beta2 が要ります。`pasmo.exe` を PATH の通ったフォルダに置くか、環境変数 `PASMO` に `pasmo.exe` の場所を入れてから、次を動かします。`x1` フォルダに `X21PLAY.COM` ができます。

```
x1\build.bat
```

ソースのフォルダの中で X21MAKER を動かすと、左下に「開発用」のボタンが出ます。X21PLAY を作り直して、動いている X1 の X21PLAY と入れ替えられます。

### フォルダの中身

| フォルダ | 中身 |
| --- | --- |
| `pc/X21MAKER` | X21MAKER（C#・WPF） |
| `pc/X21Synth` | X21Synth（C#・Windows フォーム） |
| `pc/X21Synth.Ymfm` | ymfm を C# から呼ぶための DLL（C++） |
| `pc/X21mus.Core` | X21MAKER と X21Synth の共通の部品 |
| `x1` | X21PLAY（Z80 のアセンブリ言語） |
| `domino` | Domino の音源定義ファイル |
| `template` | 音色ファイルのひな形 |
| `demo` | デモ曲 |
| `docs` | 説明書（PDF と、元の HTML） |
| `licenses` | 使わせてもらったもののライセンス |

## ライセンス

プログラムと説明書は、[MIT ライセンス](LICENSE)です。だれでも、無料で使う・配る・作り変えることができます。

Copyright (c) 2026 Kyou Ikaruga

次のものを使わせてもらっています。それぞれのライセンスは [licenses](licenses) にあります。

| 名前 | 作者 | 使っている所 | ライセンス |
| --- | --- | --- | --- |
| [ymfm](https://github.com/aaronsgiles/ymfm) | Aaron Giles | X21Synth の FM と SSG の音 | BSD 3-Clause |
| [ZX0](https://github.com/einar-saukas/ZX0) | Einar Saukas | 曲のファイル（.X21）の圧縮の形式。X21MAKER と X21PLAY | BSD 3-Clause |
| [NAudio](https://github.com/naudio/NAudio) | Mark Heath | X21Synth の MIDI の入力と音の出力 | MIT |
| [.NET](https://github.com/dotnet/runtime) | .NET Foundation とほかの協力者、Microsoft | X21MAKER・X21Synth を動かす土台 | MIT ほか |
