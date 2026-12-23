// File purpose: Oklab 45-degree gradient interpolation, 3rd-color top-down overlay blending,
// Display P3 polar color wheel math, preset swatch pages, and hex input parsing for Slate themes.

#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <sstream>
#include <string>
#include <vector>

namespace slate {

enum class ThemeWheel : int {
  Complimentary = 0,
  Analogous = 1
};

enum class ThemeTexture : int {
  Grain = 0,
  Sand = 1,
  Fine = 2,
  Linen = 3
};

struct ThemeRGBA {
  double r = 0.5;
  double g = 0.5;
  double b = 0.5;
  double a = 1.0;
};

struct ThemeHSB {
  double hue = 0.0;        // degrees [0, 360)
  double saturation = 0.0; // [0, 1]
  double brightness = 0.95;// [0, 1]
};

struct ThemeKnob {
  double hue = 0.0;      // degrees
  double distance = 0.0; // points from pad center
};

struct ThemePresetPage {
  const char* name;
  std::array<const char*, 9> colors;
  bool has_triad = false;
  std::array<const char*, 9> seconds = {};
  std::array<const char*, 9> thirds = {};
  ThemeWheel wheel = ThemeWheel::Complimentary;
};

class ThemeGradientMath {
 public:
  static constexpr double kAngleDeg = 45.0;
  static constexpr double kReach = 0.76;
  static constexpr double kOverlayPeak = 0.92;
  static constexpr double kOverlayCurve = 0.7;
  static constexpr int kSampleCount = 9;

  static constexpr double kAnalogousSpread = 40.0;
  static constexpr double kPadBrightness = 0.95;
  static constexpr double kDarkestDrag = 0.20;
  static constexpr double kPadFade = 178.0;
  static constexpr double kPadPalest = 0.10;

  static double clamp01(double v) { return std::clamp(v, 0.0, 1.0); }

  static double srgb_to_linear(double v) {
    v = clamp01(v);
    return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
  }

  static double linear_to_srgb(double v) {
    v = std::max(0.0, v);
    double enc = (v <= 0.0031308) ? (v * 12.92) : (1.055 * std::pow(v, 1.0 / 2.4) - 0.055);
    return clamp01(enc);
  }

  static bool parse_hex(const std::string& raw, ThemeRGBA& out) {
    size_t start = 0;
    while (start < raw.size() && (raw[start] == ' ' || raw[start] == '#')) ++start;
    size_t end = raw.size();
    while (end > start && raw[end - 1] == ' ') --end;
    std::string s = raw.substr(start, end - start);
    for (char c : s) {
      if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
        return false;
      }
    }
    if (s.size() == 3) {
      std::string expanded;
      for (char c : s) { expanded.push_back(c); expanded.push_back(c); }
      s = expanded;
    }
    if (s.size() != 6) return false;
    unsigned int val = 0;
    for (char c : s) {
      val <<= 4;
      if (c >= '0' && c <= '9') val |= static_cast<unsigned int>(c - '0');
      else if (c >= 'a' && c <= 'f') val |= static_cast<unsigned int>(c - 'a' + 10);
      else val |= static_cast<unsigned int>(c - 'A' + 10);
    }
    out.r = static_cast<double>((val >> 16) & 0xFF) / 255.0;
    out.g = static_cast<double>((val >> 8) & 0xFF) / 255.0;
    out.b = static_cast<double>(val & 0xFF) / 255.0;
    out.a = 1.0;
    return true;
  }

  static std::string to_hex(double r, double g, double b) {
    char buf[16];
    const int ri = static_cast<int>(std::llround(clamp01(r) * 255.0));
    const int gi = static_cast<int>(std::llround(clamp01(g) * 255.0));
    const int bi = static_cast<int>(std::llround(clamp01(b) * 255.0));
    std::snprintf(buf, sizeof(buf), "#%02X%02X%02X", ri, gi, bi);
    return std::string(buf);
  }

  // Oklab perceptual interpolation (avoids muddy sRGB midpoints).
  static ThemeRGBA mix_oklab(const ThemeRGBA& x, const ThemeRGBA& y, double t) {
    const double k = clamp01(t);
    if (k <= 0.0) return x;
    if (k >= 1.0) return y;

    auto to_oklab = [](const ThemeRGBA& c) -> std::array<double, 3> {
      const double r = srgb_to_linear(c.r);
      const double g = srgb_to_linear(c.g);
      const double b = srgb_to_linear(c.b);
      const double l = std::cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
      const double m = std::cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
      const double s = std::cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
      return {
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
      };
    };

    const auto p = to_oklab(x);
    const auto q = to_oklab(y);
    const double L = p[0] + (q[0] - p[0]) * k;
    const double A = p[1] + (q[1] - p[1]) * k;
    const double B = p[2] + (q[2] - p[2]) * k;

    const double l_ = L + 0.3963377774 * A + 0.2158037573 * B;
    const double m_ = L - 0.1055613458 * A - 0.0638541728 * B;
    const double s_ = L - 0.0894841775 * A - 1.2914855480 * B;
    const double l = l_ * l_ * l_;
    const double m = m_ * m_ * m_;
    const double s = s_ * s_ * s_;

    return {
      linear_to_srgb(+4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
      linear_to_srgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
      linear_to_srgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
      x.a + (y.a - x.a) * k
    };
  }

  static std::vector<ThemeRGBA> sample_oklab(const std::vector<ThemeRGBA>& stops, int count = kSampleCount) {
    const int n = std::max(2, count);
    std::vector<ThemeRGBA> out;
    out.reserve(static_cast<size_t>(n));
    if (stops.empty()) {
      out.assign(static_cast<size_t>(n), {0.5, 0.5, 0.5, 1.0});
      return out;
    }
    if (stops.size() == 1) {
      out.assign(static_cast<size_t>(n), stops[0]);
      return out;
    }
    for (int i = 0; i < n; ++i) {
      const double t = static_cast<double>(i) / static_cast<double>(n - 1);
      const double p = t * static_cast<double>(stops.size() - 1);
      const size_t idx = std::min(stops.size() - 2, static_cast<size_t>(p));
      out.push_back(mix_oklab(stops[idx], stops[idx + 1], p - static_cast<double>(idx)));
    }
    return out;
  }

  // Aspect-invariant 45-degree unit endpoint from top-left (x right, y down in [0,1]).
  static std::pair<double, double> unit_end_top_down(double width, double height) {
    const double w = std::max(0.0, width);
    const double h = std::max(0.0, height);
    const double n = w * w + h * h;
    if (n <= 0.0) return {1.0, 1.0};
    const double d = kReach * (w + h) * 0.5;
    return {2.0 * d * w / n, 2.0 * d * h / n};
  }

  // Core Animation unit endpoint (y up: start = (0, 1), end = (ex, 1 - ey)).
  static std::pair<double, double> unit_end_ca(double width, double height) {
    const auto [ex, ey] = unit_end_top_down(width, height);
    return {ex, 1.0 - ey};
  }

  // Gradient position t in [0, 1] at top-down point (x, y) in frame (width x height).
  static double gradient_position(double x, double y, double width, double height) {
    const double d = kReach * (std::max(0.0, width) + std::max(0.0, height)) * 0.5;
    const double len2 = 2.0 * d * d;
    if (len2 <= 0.0) return 0.0;
    return clamp01((x * d + y * d) / len2);
  }

  static double overlay_opacity(double t) {
    return kOverlayPeak * std::pow(clamp01(t), kOverlayCurve);
  }

  // Tone raw hex color with intensity (0..1) and genuine Light/Dark appearance adaptation.
  static ThemeRGBA tone_color(const ThemeRGBA& raw, double intensity, bool dark) {
    const double k = clamp01(intensity);
    const ThemeHSB hsb = rgb_to_hsb(raw.r, raw.g, raw.b);
    // Preserve true pitch black in Dark Mode and true pure white in Light Mode,
    // flipping cleanly between #000000 and #FFFFFF when switching Light/Dark mode.
    if ((hsb.brightness <= 0.08 && hsb.saturation <= 0.12) ||
        (hsb.brightness >= 0.94 && hsb.saturation <= 0.08)) {
      const double v = dark ? 0.0 : 1.0;
      return {v, v, v, 1.0};
    }
    if (dark) {
      // Rich, deep dark-mode surface preserving hue; higher intensity deepens saturation & vibrancy.
      const double darkS = std::min(hsb.saturation, 0.22 + 0.56 * k);
      const double darkB = std::clamp(0.11 + 0.22 * k + hsb.brightness * 0.07, 0.10, 0.42);
      return hsb_to_rgb(hsb.hue, darkS, darkB);
    } else {
      // Clean, luminous light-mode tint preserving hue; always bright enough for crisp dark ink.
      const double lightS = std::min(hsb.saturation, 0.08 + 0.44 * k);
      const double lightB = std::clamp(0.86 + (1.0 - k) * 0.11 + hsb.brightness * 0.02, 0.85, 0.98);
      return hsb_to_rgb(hsb.hue, lightS, lightB);
    }
  }

  // Exact RGB color at top-down (x, y) in window of size (w, h) for 1..3 colors + intensity.
  static ThemeRGBA sample_shell_at(double x, double y, double width, double height,
                                   const std::vector<ThemeRGBA>& toned_colors) {
    if (toned_colors.empty()) return {0.11, 0.11, 0.12, 1.0};
    if (toned_colors.size() == 1) return toned_colors[0];
    const double t = gradient_position(x, y, width, height);
    ThemeRGBA base = mix_oklab(toned_colors[0], toned_colors[1], t);
    if (toned_colors.size() >= 3 && height > 0.0) {
      const double ty = clamp01(y / height);
      const double a = overlay_opacity(ty);
      const ThemeRGBA& ov = toned_colors[2];
      base.r = base.r + (ov.r - base.r) * a;
      base.g = base.g + (ov.g - base.g) * a;
      base.b = base.b + (ov.b - base.b) * a;
    }
    return base;
  }

  // HSB <-> RGB helpers
  static ThemeHSB rgb_to_hsb(double r, double g, double b) {
    const double mx = std::max({r, g, b});
    const double mn = std::min({r, g, b});
    const double d = mx - mn;
    double h = 0.0;
    if (d > 1e-9) {
      if (mx == r) h = std::fmod((g - b) / d, 6.0);
      else if (mx == g) h = (b - r) / d + 2.0;
      else h = (r - g) / d + 4.0;
      h = std::fmod(h * 60.0 + 360.0, 360.0);
    }
    return {h, mx <= 1e-9 ? 0.0 : d / mx, mx};
  }

  static ThemeRGBA hsb_to_rgb(double hue_deg, double sat, double brt) {
    const double h = std::fmod(std::fmod(hue_deg, 360.0) + 360.0, 360.0) / 60.0;
    const double s = clamp01(sat);
    const double v = clamp01(brt);
    const double c = v * s;
    const double x = c * (1.0 - std::fabs(std::fmod(h, 2.0) - 1.0));
    const double m = v - c;
    double r = 0, g = 0, b = 0;
    if (h < 1.0) { r = c; g = x; }
    else if (h < 2.0) { r = x; g = c; }
    else if (h < 3.0) { g = c; b = x; }
    else if (h < 4.0) { g = x; b = c; }
    else if (h < 5.0) { r = x; b = c; }
    else { r = c; b = x; }
    return {r + m, g + m, b + m, 1.0};
  }

  // Display P3 polar pad coordinates (matching wide-gamut wheel feel).
  static ThemeHSB pad_hsb(const std::string& hex) {
    ThemeRGBA c;
    if (!parse_hex(hex, c)) return {0.0, 0.0, 0.5};
    const double r = srgb_to_linear(c.r);
    const double g = srgb_to_linear(c.g);
    const double b = srgb_to_linear(c.b);
    return rgb_to_hsb(
      linear_to_srgb(0.8224621 * r + 0.1775380 * g),
      linear_to_srgb(0.0331941 * r + 0.9668058 * g),
      linear_to_srgb(0.0170827 * r + 0.0723974 * g + 0.9105199 * b));
  }

  static std::string pad_hex(double hue_deg, double sat, double brt) {
    const ThemeRGBA p = hsb_to_rgb(hue_deg, sat, brt);
    const double r = srgb_to_linear(p.r);
    const double g = srgb_to_linear(p.g);
    const double b = srgb_to_linear(p.b);
    return to_hex(
      linear_to_srgb(1.2249401 * r - 0.2249404 * g),
      linear_to_srgb(-0.0420569 * r + 1.0420571 * g),
      linear_to_srgb(-0.0196376 * r - 0.0786361 * g + 1.0982735 * b));
  }

  static bool is_greyscale(const std::string& hex) {
    ThemeRGBA c;
    if (!parse_hex(hex, c)) return true;
    return rgb_to_hsb(c.r, c.g, c.b).saturation < 0.01;
  }

  static double pad_saturation(double distance) {
    return std::max(kPadPalest, std::min(1.0, 1.0 - distance / kPadFade));
  }

  static double pad_distance(const std::string& hex) {
    if (is_greyscale(hex)) return 0.0;
    return (1.0 - std::min(1.0, pad_hsb(hex).saturation)) * kPadFade;
  }

  static std::vector<double> wheel_offsets(ThemeWheel wheel, size_t count) {
    std::vector<double> all;
    if (wheel == ThemeWheel::Analogous) {
      all = {0.0, kAnalogousSpread, -kAnalogousSpread};
    } else {
      all = (count >= 3) ? std::vector<double>{0.0, 150.0, 210.0}
                         : std::vector<double>{0.0, 180.0};
    }
    const size_t n = std::min<size_t>(count, 3);
    all.resize(n);
    return all;
  }

  static std::vector<std::string> build_wheel_set(double hue, double sat, double brt,
                                                  size_t count, ThemeWheel wheel) {
    const auto offs = wheel_offsets(wheel, std::max<size_t>(1, count));
    std::vector<std::string> out;
    out.reserve(offs.size());
    for (double o : offs) out.push_back(pad_hex(hue + o, sat, brt));
    return out;
  }

  static std::vector<ThemeKnob> knobs_for(const std::vector<std::string>& keys,
                                          ThemeWheel wheel,
                                          bool has_held,
                                          const ThemeHSB& held) {
    std::vector<ThemeKnob> out;
    const size_t n = std::min<size_t>(keys.size(), 3);
    if (n == 0) return out;
    if (has_held && pad_hex(held.hue, held.saturation, held.brightness) == keys[0]) {
      const double dist = (1.0 - std::min(1.0, held.saturation)) * kPadFade;
      for (double o : wheel_offsets(wheel, n)) out.push_back({held.hue + o, dist});
      return out;
    }
    for (size_t i = 0; i < n; ++i) {
      out.push_back({pad_hsb(keys[i]).hue, pad_distance(keys[i])});
    }
    return out;
  }

  static bool can_add(const std::vector<std::string>& keys) {
    return !keys.empty() && keys.size() < 3 && !is_greyscale(keys[0]);
  }

  static bool can_remove(const std::vector<std::string>& keys) {
    return !keys.empty();
  }

  static void add_color(std::vector<std::string>& keys, ThemeWheel& wheel,
                        bool has_held, const ThemeHSB& held) {
    if (!can_add(keys)) return;
    const ThemeWheel next_w = (keys.size() == 1) ? ThemeWheel::Complimentary : wheel;
    ThemeHSB p = (has_held && pad_hex(held.hue, held.saturation, held.brightness) == keys[0])
      ? held : pad_hsb(keys[0]);
    auto generated = build_wheel_set(p.hue, p.saturation, p.brightness, keys.size() + 1, next_w);
    std::vector<std::string> next;
    next.push_back(keys[0]);
    for (size_t i = 1; i < generated.size(); ++i) next.push_back(generated[i]);
    keys = std::move(next);
    wheel = next_w;
  }

  static void remove_color(std::vector<std::string>& keys, ThemeWheel wheel,
                           bool has_held, const ThemeHSB& held) {
    if (keys.size() <= 1) { keys.clear(); return; }
    ThemeHSB p = (has_held && pad_hex(held.hue, held.saturation, held.brightness) == keys[0])
      ? held : pad_hsb(keys[0]);
    auto generated = build_wheel_set(p.hue, p.saturation, p.brightness, keys.size() - 1, wheel);
    std::vector<std::string> next;
    next.push_back(keys[0]);
    for (size_t i = 1; i < generated.size(); ++i) next.push_back(generated[i]);
    keys = std::move(next);
  }

  static std::vector<std::string> dragged(const std::vector<std::string>& keys,
                                          size_t handle, double hue, double sat,
                                          ThemeWheel wheel, bool has_held,
                                          ThemeHSB& io_held) {
    double brt = kPadBrightness;
    if (has_held && !keys.empty() &&
        pad_hex(io_held.hue, io_held.saturation, io_held.brightness) == keys[0]) {
      brt = io_held.brightness;
    } else if (!keys.empty()) {
      const double b = pad_hsb(keys[0]).brightness;
      brt = is_greyscale(keys[0]) ? std::max(b, kDarkestDrag) : b;
    }
    const size_t count = std::max<size_t>(1, std::min<size_t>(keys.size(), 3));
    const auto offs = wheel_offsets(wheel, count);
    const double turn = offs[std::min(handle, offs.size() - 1)];
    const double base_hue = std::fmod(std::fmod(hue - turn, 360.0) + 360.0, 360.0);
    io_held = {base_hue, clamp01(sat), brt};
    return build_wheel_set(base_hue, sat, brt, count, wheel);
  }

  // Parse 1..3 hex codes separated by space or comma (e.g. "#FF8558" or "#F25E6B, #34E895").
  static std::vector<std::string> parse_hex_list(const std::string& input) {
    std::vector<std::string> out;
    std::string cleaned = input;
    for (char& c : cleaned) if (c == ',' || c == ';' || c == '\t') c = ' ';
    std::istringstream iss(cleaned);
    std::string tok;
    while (iss >> tok && out.size() < 3) {
      ThemeRGBA rgba;
      if (!parse_hex(tok, rgba)) return {};
      out.push_back(to_hex(rgba.r, rgba.g, rgba.b));
    }
    return out;
  }

  static const std::array<ThemePresetPage, 5>& preset_pages() {
    static const std::array<ThemePresetPage, 5> kPages = {{
      {
        "Vibrant",
        {"#F2EAE4", "#F29BBB", "#A6729D", "#F25E6B", "#FF8558", "#F8D558", "#34E895", "#6CBAD9", "#666789"},
        false, {}, {}, ThemeWheel::Complimentary
      },
      {
        "Gradients",
        {"#F2EAE4", "#F29BBB", "#A6729D", "#F25E6B", "#FF8558", "#F8D558", "#34E895", "#6CBAD9", "#666789"},
        true,
        {"#EFF1E3", "#EFB19B", "#A6727F", "#EAAF5A", "#F0E941", "#A4F454", "#38E5E7", "#7F7EDC", "#7F6589"},
        {"#F3E4E7", "#EE9BEA", "#8A73A1", "#F25EC3", "#FF5597", "#FF7567", "#7BE762", "#5CD8B8", "#607D88"},
        ThemeWheel::Analogous
      },
      {
        "Pastel",
        {"#FEFBFA", "#FFE9F3", "#F1D1EC", "#FFCBD1", "#FFE0D3", "#FFF9E5", "#DEFDEB", "#DCF3FC", "#C5C6E5"},
        false, {}, {}, ThemeWheel::Complimentary
      },
      {
        "Muted",
        {"#4E3A5A", "#693558", "#8F4042", "#B16D40", "#D7B35D", "#CDCCA4", "#7AA982", "#226149", "#26456B"},
        false, {}, {}, ThemeWheel::Complimentary
      },
      {
        "Monochrome",
        {"#FFFFFF", "#E6E6E6", "#CCCCCC", "#B2B2B2", "#808080", "#666666", "#333333", "#1A1A1A", "#000000"},
        false, {}, {}, ThemeWheel::Complimentary
      }
    }};
    return kPages;
  }
};

} // namespace slate
