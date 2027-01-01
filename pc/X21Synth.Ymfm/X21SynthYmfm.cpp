// X21Synth.Ymfm：ymfm（ymfm フォルダ。BSD 3条項、Copyright (c) 2021, Aaron Giles）の
// YM2151 と SSG を、C# から呼べるようにする小さな DLL。
// 作り方は build.bat。

#include "ymfm/ymfm_opm.h"
#include "ymfm/ymfm_ssg.h"

#define X21_EXPORT extern "C" __declspec(dllexport)

namespace
{
	// ymfm に渡す相手。タイマーや割込みは使わないので、何もしない既定のままでよい
	struct Opm
	{
		ymfm::ymfm_interface intf;
		ymfm::ym2151 chip;
		Opm() : chip(intf) { chip.reset(); }
	};

	struct Ssg
	{
		ymfm::ymfm_interface intf;
		ymfm::ssg_engine chip;
		Ssg() : chip(intf) { chip.reset(); }
	};
}

// ---- YM2151 ----

X21_EXPORT void *x21_opm_create() { return new Opm(); }
X21_EXPORT void x21_opm_destroy(void *h) { delete static_cast<Opm *>(h); }
X21_EXPORT void x21_opm_reset(void *h) { static_cast<Opm *>(h)->chip.reset(); }

// クロック（Hz）から、1サンプルの周波数（Hz）を返す。YM2151 はクロック÷64
X21_EXPORT uint32_t x21_opm_sample_rate(void *h, uint32_t clock)
{
	return static_cast<Opm *>(h)->chip.sample_rate(clock);
}

X21_EXPORT void x21_opm_write(void *h, uint8_t reg, uint8_t data)
{
	auto &chip = static_cast<Opm *>(h)->chip;
	chip.write_address(reg);
	chip.write_data(data);
}

// n サンプル作る。out には L,R の順に 2×n 個入る
X21_EXPORT void x21_opm_generate(void *h, int32_t *out, uint32_t n)
{
	auto &chip = static_cast<Opm *>(h)->chip;
	ymfm::ym2151::output_data o;
	for (uint32_t i = 0; i < n; i++)
	{
		chip.generate(&o, 1);
		out[i * 2 + 0] = o.data[0];
		out[i * 2 + 1] = o.data[1];
	}
}

// ---- SSG ----

X21_EXPORT void *x21_ssg_create() { return new Ssg(); }
X21_EXPORT void x21_ssg_destroy(void *h) { delete static_cast<Ssg *>(h); }
X21_EXPORT void x21_ssg_reset(void *h) { static_cast<Ssg *>(h)->chip.reset(); }

// 1サンプルの周波数はクロック÷8（ymfm の SSG の作り）
X21_EXPORT uint32_t x21_ssg_clock_divider() { return ymfm::ssg_engine::CLOCK_DIVIDER; }

X21_EXPORT void x21_ssg_write(void *h, uint8_t reg, uint8_t data)
{
	static_cast<Ssg *>(h)->chip.write(reg, data);
}

// n サンプル作る。out には A,B,C の順に 3×n 個入る（ch ごとの振れ幅。0〜32767 くらい）
X21_EXPORT void x21_ssg_generate(void *h, int32_t *out, uint32_t n)
{
	auto &chip = static_cast<Ssg *>(h)->chip;
	ymfm::ssg_engine::output_data o;
	for (uint32_t i = 0; i < n; i++)
	{
		chip.clock();
		chip.output(o);
		out[i * 3 + 0] = o.data[0];
		out[i * 3 + 1] = o.data[1];
		out[i * 3 + 2] = o.data[2];
	}
}
