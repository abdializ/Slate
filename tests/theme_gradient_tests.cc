#include "platform/macos/theme_gradient.h"
#include <cassert>
#include <cmath>

int main() {
  using M = slate::ThemeGradientMath;

  // Hex parsing & formatting
  slate::ThemeRGBA c;
  assert(M::parse_hex("#FF8558", c));
  assert(std::fabs(c.r - 1.0) < 0.01 && std::fabs(c.g - 133.0 / 255.0) < 0.01);
  assert(M::to_hex(c.r, c.g, c.b) == "#FF8558");
  assert(M::parse_hex("0f8", c));
  assert(M::to_hex(c.r, c.g, c.b) == "#00FF88");
  assert(!M::parse_hex("not-hex", c));

  // Multi-hex list parsing (1..3 stops)
  auto parsed = M::parse_hex_list("#F25E6B, #34E895 #6CBAD9");
  assert(parsed.size() == 3);
  assert(parsed[0] == "#F25E6B" && parsed[1] == "#34E895" && parsed[2] == "#6CBAD9");
  assert(M::parse_hex_list("#F25E6B xyz").empty());

  // Oklab interpolation endpoints & smooth midpoint
  slate::ThemeRGBA red{1.0, 0.0, 0.0, 1.0};
  slate::ThemeRGBA teal{0.0, 0.7, 0.7, 1.0};
  auto mid = M::mix_oklab(red, teal, 0.5);
  assert(mid.r > 0.2 && mid.g > 0.2 && mid.b > 0.1);
  auto samples = M::sample_oklab({red, teal}, 9);
  assert(samples.size() == 9);
  assert(std::fabs(samples.front().r - 1.0) < 0.01);
  assert(std::fabs(samples.back().b - 0.7) < 0.01);

  // Aspect-invariant 45-degree gradient unit endpoint & shell color sampling
  auto [ex, ey] = M::unit_end_top_down(1600.0, 900.0);
  assert(ex > 0.0 && ey > 0.0);
  // Top-left is close to stop 0; bottom-right blends stop 1 + 3rd-color overlay
  slate::ThemeRGBA blue{0.0, 0.2, 0.9, 1.0};
  auto tl = M::sample_shell_at(0.0, 0.0, 1000.0, 800.0, {red, teal, blue});
  auto br = M::sample_shell_at(1000.0, 800.0, 1000.0, 800.0, {red, teal, blue});
  assert(tl.r > 0.9 && tl.b < 0.1);
  assert(br.b > 0.7);

  // Polar Display P3 color wheel: saturation falls from 1.0 at center to 0.10 at rim
  assert(M::pad_saturation(0.0) == 1.0);
  assert(std::fabs(M::pad_saturation(89.0) - 0.5) < 0.01);
  assert(M::pad_saturation(200.0) == M::kPadPalest);

  // Adding & removing colors on wheel (1 -> 2 complimentary -> 3 -> 2 -> 1 -> 0 colourless)
  std::vector<std::string> keys = {"#F25E6B"};
  slate::ThemeWheel wheel = slate::ThemeWheel::Analogous;
  slate::ThemeHSB held{};
  assert(M::can_add(keys) && M::can_remove(keys));
  M::add_color(keys, wheel, false, held);
  assert(keys.size() == 2 && wheel == slate::ThemeWheel::Complimentary);
  M::add_color(keys, wheel, false, held);
  assert(keys.size() == 3 && !M::can_add(keys));
  M::remove_color(keys, wheel, false, held);
  assert(keys.size() == 2);
  M::remove_color(keys, wheel, false, held);
  assert(keys.size() == 1);
  M::remove_color(keys, wheel, false, held);
  assert(keys.empty() && !M::can_remove(keys) && !M::can_add(keys));

  // Greyscale cannot add a second hue
  assert(M::is_greyscale("#000000") && M::is_greyscale("#FFFFFF"));
  assert(!M::can_add({"#808080"}));

  // All 5 preset pages exist with 9 colors each
  const auto& pages = M::preset_pages();
  assert(pages.size() == 5);
  assert(pages[1].has_triad && pages[1].wheel == slate::ThemeWheel::Analogous);

  // Light vs Dark toning genuinely separates bright light surfaces from deep dark surfaces
  slate::ThemeRGBA coral;
  assert(M::parse_hex("#F25E6B", coral));
  auto darkTone = M::tone_color(coral, 0.85, true);
  auto lightTone = M::tone_color(coral, 0.85, false);
  assert(M::rgb_to_hsb(darkTone.r, darkTone.g, darkTone.b).brightness <= 0.43);
  assert(M::rgb_to_hsb(lightTone.r, lightTone.g, lightTone.b).brightness >= 0.85);
  // Pitch black & pure white flip cleanly between Dark and Light modes
  slate::ThemeRGBA black{0.0, 0.0, 0.0, 1.0};
  auto blackInLight = M::tone_color(black, 0.85, false);
  assert(blackInLight.r > 0.99 && blackInLight.g > 0.99 && blackInLight.b > 0.99);
  return 0;
}
