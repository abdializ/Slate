// File purpose: Implements SlatePeekStage — native Link Peek overlay with Genie mesh entrance
// and dismissal, uniform fixed-viewport scaling, trackpad pinch-to-expand/close, inverse mouse
// coordinate remapping, and zero-reload promotion to a full tab or Split View.

#import "platform/macos/peek_overlay.h"
#import "platform/macos/peek_mesh.h"
#import "platform/macos/favicon_loader.h"
#import "platform/macos/privacy_security.h"
#import "engine/webkit_shields.h"
#import "engine/swipe_navigation.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <cmath>
#import <vector>

namespace {

constexpr double kOpenThreshold = 0.30;
constexpr double kCloseThreshold = -0.25;
constexpr double kSpreadToTab = 0.40;
constexpr double kFullAt = 1.20;
constexpr double kPromotedValue = kSpreadToTab * kFullAt;
constexpr double kReadyTimeout = 0.14;
constexpr double kFadeSeconds = 0.15;
constexpr int kMeshRows = 36;
constexpr int kMeshCols = 4;
constexpr double kGenieOpenResponse = 0.20;
constexpr double kGenieCloseResponse = 0.17;
constexpr double kScrimResponse = 0.26;
constexpr double kRestWithin = 1.0;
constexpr double kNeckWidthFraction = 0.12;
constexpr double kBottomLinkStagger = 0.75;
constexpr double kCloseFadeSpan = 0.40;
constexpr double kStartScale = 0.12;
constexpr double kSmallestScale = 0.50;
constexpr CGFloat kInsetFraction = 0.055;
constexpr CGFloat kMinInset = 18.0;
constexpr CGFloat kPeekBarHeight = 38.0;
constexpr CGFloat kCardPadding = 1.0;
constexpr CGFloat kCardCornerRadius = 14.0;
constexpr CGFloat kSourceWidth = 28.0;
constexpr CGFloat kSourceHeight = 18.0;

inline double ClampUnit(double v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }
inline double Lerp(double a, double b, double t) { return a + (b - a) * t; }
inline double SmoothStep(double v) {
  const double x = ClampUnit(v);
  return x * x * (3.0 - 2.0 * x);
}
inline CGPoint RectCenter(CGRect r) { return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }
inline CGRect LerpRect(CGRect a, CGRect b, double t) {
  return CGRectMake(Lerp(a.origin.x, b.origin.x, t),
                    Lerp(a.origin.y, b.origin.y, t),
                    Lerp(a.size.width, b.size.width, t),
                    Lerp(a.size.height, b.size.height, t));
}
inline double RubberExpand(double e) {
  const double knee = 2.0 - kFullAt;
  if (e <= knee) return e;
  const double u = ClampUnit((e - knee) / (2.0 * (kFullAt - 1.0)));
  return knee + (1.0 - knee) * (2.0 * u - u * u);
}

struct SlatePeekSpring {
  double value = 0.0;
  double velocity = 0.0;
  double target = 0.0;
  double response = 0.20;

  SlatePeekSpring() = default;
  SlatePeekSpring(double v, double r) : value(v), velocity(0.0), target(v), response(r) {}

  void aim(double nextTarget, double nextResponse = -1.0) {
    target = nextTarget;
    if (nextResponse > 0.0) response = nextResponse;
  }
  void jump(double v) {
    value = v;
    target = v;
    velocity = 0.0;
  }
  void step(double dt) {
    if (dt <= 0.0 || response <= 0.0) return;
    const double w = 2.0 * M_PI / response;
    const double d0 = value - target;
    const double v0 = velocity;
    const double decay = std::exp(-w * dt);
    const double d = (d0 + (v0 + w * d0) * dt) * decay;
    velocity = (v0 - w * (v0 + w * d0) * dt) * decay;
    value = target + d;
  }
  bool settled(double tolerance) const {
    return std::fabs(value - target) <= tolerance && std::fabs(velocity) <= tolerance * 20.0;
  }
  static double remaining(double t, double resp) {
    if (t <= 0.0) return 1.0;
    const double w = 2.0 * M_PI / resp;
    return (1.0 + w * t) * std::exp(-w * t);
  }
};

struct SlatePeekAffine {
  double s = 1.0;
  double tx = 0.0;
  double ty = 0.0;

  static SlatePeekAffine identity() { return {1.0, 0.0, 0.0}; }
  static SlatePeekAffine mapping(CGRect from, CGRect to) {
    const double scale = from.size.width > 0.0 ? to.size.width / from.size.width : 1.0;
    return {scale, to.origin.x - scale * from.origin.x, to.origin.y - scale * from.origin.y};
  }
  static SlatePeekAffine scaleAbout(double scale, CGPoint c) {
    return {scale, c.x - scale * c.x, c.y - scale * c.y};
  }
  CGPoint apply(CGPoint p) const { return CGPointMake(s * p.x + tx, s * p.y + ty); }
  CGRect apply(CGRect r) const { return CGRectMake(s * r.origin.x + tx, s * r.origin.y + ty, s * r.size.width, s * r.size.height); }
  SlatePeekAffine then(const SlatePeekAffine &next) const {
    return {next.s * s, next.s * tx + next.tx, next.s * ty + next.ty};
  }
  SlatePeekAffine inverse() const {
    const double invS = (s > 1e-6) ? (1.0 / s) : 1.0;
    return {invS, -tx * invS, -ty * invS};
  }
  CATransform3D layerTransform(CGPoint anchor, double height, bool topDown) const {
    const SlatePeekAffine local = topDown ? *this : SlatePeekAffine{s, tx, height * (1.0 - s) - ty};
    const double cx = local.tx - anchor.x + local.s * anchor.x;
    const double cy = local.ty - anchor.y + local.s * anchor.y;
    return CATransform3DConcat(CATransform3DMakeScale(local.s, local.s, 1.0),
                               CATransform3DMakeTranslation(cx, cy, 0.0));
  }
};

struct SlatePeekGeometry {
  CGSize stage = CGSizeZero;
  CGRect page = CGRectZero;
  CGRect rest = CGRectZero;
  CGRect card = CGRectZero;
  CGRect source = CGRectZero;
  double restRadius = kCardCornerRadius;
  double tabTopRadius = 0.0;
  double tabBottomRadius = 10.0;

  bool valid() const {
    return stage.width > 10.0 && stage.height > 10.0 &&
           page.size.width > 10.0 && page.size.height > 10.0 &&
           rest.size.width > 10.0 && card.size.width > 10.0 && card.size.height > 10.0;
  }
};

struct SlatePeekFrame {
  SlatePeekAffine card = SlatePeekAffine::identity();
  SlatePeekAffine page = SlatePeekAffine::identity();
  CGRect shownPage = CGRectZero;
  double cardAlpha = 0.0;
  double chromeAlpha = 1.0;
  double scrimAlpha = 0.0;
  double topRadius = kCardCornerRadius;
  double bottomRadius = kCardCornerRadius;
  double residual = 0.0;
  std::vector<CGPoint> from;
  std::vector<CGPoint> to;

  bool warping() const { return !from.empty() && from.size() == to.size(); }
};

enum class PeekPhase { Idle, Waiting, Entering, Open, Gesture, Settling, Closing, Promoting, Finished };
enum class PeekEntrance { Genie, Affine, Fade };
enum class PeekOutcome { None, Closed, Promoted };

struct SlatePeekMotion {
  PeekPhase phase = PeekPhase::Idle;
  PeekEntrance entrance = PeekEntrance::Genie;
  PeekOutcome outcome = PeekOutcome::None;
  SlatePeekGeometry geometry;
  bool reduce = false;
  bool canWarp = true;
  bool reported = false;

  SlatePeekSpring m{0.0, 0.20};
  SlatePeekSpring presence{1.0, 0.26};
  SlatePeekSpring warp{0.0, 0.22};
  std::vector<CGPoint> residual;
  double alphaResidual = 0.0;
  double scrimResidual = 0.0;
  double fadeFrom = 1.0;
  double fadeTo = 1.0;
  double fadeStart = 0.0;
  double genieStart = 0.0;
  double closeStart = 0.0;
  SlatePeekAffine closeCard = SlatePeekAffine::identity();
  std::vector<CGPoint> closeFrom;
  std::vector<CGPoint> closeOffsets;
  double closeAlpha = 1.0;
  double closeScrim = 1.0;
  double closeChrome = 1.0;
  bool hasCommitted = false;
  SlatePeekFrame committed;
  double committedAt = 0.0;
  double waitingSince = 0.0;
  double gestureBase = 0.0;
  double gestureSampleT = 0.0;
  double gestureSampleM = 0.0;
  double clock = 0.0;

  bool animating() const {
    return phase == PeekPhase::Waiting || phase == PeekPhase::Entering ||
           phase == PeekPhase::Gesture || phase == PeekPhase::Settling ||
           phase == PeekPhase::Closing || phase == PeekPhase::Promoting;
  }
  bool terminal() const {
    return phase == PeekPhase::Idle || phase == PeekPhase::Closing ||
           phase == PeekPhase::Promoting || phase == PeekPhase::Finished;
  }
  bool warpingEntrance() const { return phase == PeekPhase::Entering && entrance == PeekEntrance::Genie; }
  bool warpingClose() const { return phase == PeekPhase::Closing && !closeFrom.empty(); }

  void begin(double now) {
    phase = PeekPhase::Waiting;
    entrance = reduce ? PeekEntrance::Fade : (canWarp ? PeekEntrance::Genie : PeekEntrance::Affine);
    outcome = PeekOutcome::None;
    reported = false;
    m.jump(0.0);
    presence.jump(1.0);
    warp.jump(0.0);
    clearResidual();
    fadeFrom = 1.0;
    fadeTo = 1.0;
    fadeStart = now;
    hasCommitted = false;
    closeFrom.clear();
    closeOffsets.clear();
    waitingSince = now;
    clock = now;
  }

  void setGeometry(const SlatePeekGeometry &next, double now) {
    const bool first = !geometry.valid();
    geometry = next;
    if (first) return;
    if (phase == PeekPhase::Entering || phase == PeekPhase::Gesture || phase == PeekPhase::Settling) {
      snapOpen(now);
    } else if (phase == PeekPhase::Closing) {
      finish(PeekOutcome::Closed);
    } else if (phase == PeekPhase::Promoting) {
      finish(PeekOutcome::Promoted);
    }
  }

  void markReady(double now) {
    if (phase == PeekPhase::Waiting && geometry.valid()) {
      startEntrance(now);
    }
  }

  void fallBack(double now) {
    if (!warpingEntrance()) return;
    entrance = PeekEntrance::Affine;
    presence.jump(0.0);
    presence.aim(1.0, 0.24);
    genieStart = now;
  }

  bool settleEntrance(double now) {
    if ((phase != PeekPhase::Waiting && phase != PeekPhase::Entering) || !geometry.valid()) return false;
    clock = now;
    snapOpen(now);
    return true;
  }

  void cancel() {
    phase = PeekPhase::Finished;
    outcome = PeekOutcome::None;
    reported = true;
  }

  PeekOutcome takeOutcome() {
    if (reported || outcome == PeekOutcome::None) return PeekOutcome::None;
    reported = true;
    return outcome;
  }

  bool close(double now) {
    if (terminal()) return false;
    clock = now;
    if (phase == PeekPhase::Waiting) {
      finish(PeekOutcome::Closed);
      return true;
    }
    const bool hadCommitted = hasCommitted;
    const SlatePeekFrame shown = committed;
    freeze(now);
    phase = PeekPhase::Closing;
    if (reduce) {
      fadeFrom = fadeValue(now);
      fadeTo = 0.0;
      fadeStart = now;
    } else if (canWarp && hadCommitted && geometry.valid()) {
      startGenieClose(shown, clock);
    } else {
      presence.aim(0.0, 0.20);
      m.aim(std::min(m.value, 0.0), 0.20);
    }
    return true;
  }

  bool promote(double now) {
    if (terminal()) return false;
    clock = now;
    if (phase == PeekPhase::Waiting) {
      entrance = PeekEntrance::Affine;
      presence.jump(reduce ? 1.0 : 0.0);
    }
    freeze(now);
    phase = PeekPhase::Promoting;
    if (reduce) {
      m.jump(kPromotedValue);
      presence.jump(1.0);
      warp.jump(0.0);
      clearResidual();
      fadeFrom = 1.0;
      fadeTo = 1.0;
      fadeStart = now;
    } else {
      m.aim(kPromotedValue, 0.22);
      presence.aim(1.0, 0.22);
    }
    return true;
  }

  bool gestureBegan(double now) {
    if (phase == PeekPhase::Entering) {
      clock = now;
      freeze(now);
    } else if (phase == PeekPhase::Open || phase == PeekPhase::Settling) {
      clock = now;
    } else if (phase != PeekPhase::Gesture) {
      return false;
    }
    phase = PeekPhase::Gesture;
    gestureBase = m.value;
    m.aim(m.value);
    m.velocity = 0.0;
    gestureSampleT = now;
    gestureSampleM = m.value;
    return true;
  }

  void gestureChanged(double total, double now) {
    if (phase != PeekPhase::Gesture || reduce) return;
    const double val = std::min(std::max(gestureBase + total, -1.0), 1.2);
    const double dt = now - gestureSampleT;
    if (dt > 0.001) {
      m.velocity = 0.6 * m.velocity + 0.4 * (val - gestureSampleM) / dt;
    }
    m.value = val;
    m.target = val;
    gestureSampleT = now;
    gestureSampleM = val;
  }

  int gestureEnded(double total, bool cancelled, double now) {
    if (phase != PeekPhase::Gesture) return 0;
    const double val = gestureBase + total;
    if (!cancelled && val >= kOpenThreshold) {
      promote(now);
      return 1;
    }
    if (!cancelled && val <= kCloseThreshold) {
      close(now);
      return -1;
    }
    phase = PeekPhase::Settling;
    m.aim(0.0, 0.20);
    return 0;
  }

  void advance(double now) {
    const double dt = std::max(0.0, now - clock);
    clock = now;
    switch (phase) {
      case PeekPhase::Waiting:
        if (geometry.valid() && now - waitingSince >= kReadyTimeout) {
          startEntrance(now);
        }
        break;
      case PeekPhase::Entering:
        if (entrance == PeekEntrance::Genie) {
          if (genieSettled(now - genieStart, true)) snapOpen(now);
        } else if (entrance == PeekEntrance::Affine) {
          presence.step(dt);
          if (presence.settled(1e-3)) snapOpen(now);
        } else {
          if (fadeValue(now) >= 1.0) snapOpen(now);
        }
        break;
      case PeekPhase::Gesture:
        warp.step(dt);
        presence.step(dt);
        break;
      case PeekPhase::Settling:
        warp.step(dt);
        presence.step(dt);
        m.step(dt);
        if (m.settled(5e-4) && warp.settled(1e-3) && presence.settled(1e-3)) {
          snapOpen(now);
        }
        break;
      case PeekPhase::Closing:
        if (warpingClose()) {
          if (genieSettled(now - closeStart, false)) finish(PeekOutcome::Closed);
        } else {
          warp.step(dt);
          m.step(dt);
          presence.step(dt);
          if (reduce ? (fadeValue(now) <= 0.0) : (presence.value <= 0.02)) {
            finish(PeekOutcome::Closed);
          }
        }
        break;
      case PeekPhase::Promoting:
        if (reduce) {
          if (now - fadeStart >= kFadeSeconds) finish(PeekOutcome::Promoted);
        } else {
          warp.step(dt);
          m.step(dt);
          presence.step(dt);
          if (m.settled(4e-4) && presence.settled(1e-3) && warp.settled(1e-3)) {
            m.jump(kPromotedValue);
            presence.jump(1.0);
            warp.jump(0.0);
            clearResidual();
            finish(PeekOutcome::Promoted);
          }
        }
        break;
      default:
        break;
    }
    if (warp.target == 0.0 && std::fabs(warp.value) < 1e-4 && !residual.empty()) {
      warp.jump(0.0);
      clearResidual();
    }
  }

  SlatePeekFrame frame(double now) const {
    SlatePeekFrame f;
    const SlatePeekGeometry &g = geometry;
    if (!g.valid()) return f;
    const SlatePeekAffine base = SlatePeekAffine::mapping(g.page, g.rest);
    if (phase == PeekPhase::Finished && outcome == PeekOutcome::Promoted) {
      f.cardAlpha = 1.0;
      f.chromeAlpha = 0.0;
      f.scrimAlpha = 0.0;
      f.topRadius = g.tabTopRadius;
      f.bottomRadius = g.tabBottomRadius;
      f.shownPage = g.page;
      return f;
    }
    f.topRadius = g.restRadius;
    f.bottomRadius = g.restRadius;
    if (phase == PeekPhase::Waiting || phase == PeekPhase::Idle ||
        (phase == PeekPhase::Finished && outcome != PeekOutcome::Promoted)) {
      f.page = base;
      f.shownPage = g.rest;
      return f;
    }
    if (warpingClose()) {
      const double t = now - closeStart;
      const CGRect shrink = closeCard.apply(g.card);
      f.card = closeCard;
      f.page = base.then(closeCard);
      f.shownPage = f.page.apply(g.page);
      f.from = closeFrom;
      const auto rows = rowAways(shrink, t, false);
      const auto funnel = genieGrid(shrink, rows);
      const size_t stride = kMeshCols + 1;
      f.to.resize(funnel.size());
      for (size_t i = 0; i < funnel.size(); ++i) {
        const double keep = 1.0 - rows[i / stride];
        const CGPoint o = closeOffsets[i];
        f.to[i] = CGPointMake(funnel[i].x + o.x * keep, funnel[i].y + o.y * keep);
      }
      double minRow = 1.0;
      for (double v : rows) minRow = std::min(minRow, v);
      f.cardAlpha = closeAlpha * SmoothStep((1.0 - minRow) / kCloseFadeSpan);
      f.scrimAlpha = closeScrim * SlatePeekSpring::remaining(t, kScrimResponse);
      f.chromeAlpha = closeChrome;
      f.residual = 1.0;
      return f;
    }
    if (warpingEntrance()) {
      const double t = now - genieStart;
      f.page = base;
      f.from = restGrid();
      f.to = genieGrid(g.card, rowAways(g.card, t, true));
      f.cardAlpha = 1.0;
      f.scrimAlpha = 1.0 - SlatePeekSpring::remaining(t, kScrimResponse);
      f.residual = 1.0;
      f.shownPage = g.rest;
      return f;
    }
    const double mv = m.value;
    const double e = mv >= 0.0 ? RubberExpand(mv / kSpreadToTab) : 0.0;
    const SlatePeekAffine expand = mv >= 0.0
      ? SlatePeekAffine::mapping(g.rest, LerpRect(g.rest, g.page, e))
      : SlatePeekAffine::scaleAbout(std::max(kSmallestScale, 1.0 + mv), RectCenter(g.card));
    const double a = presence.value;
    const CGPoint cs = RectCenter(g.card);
    const CGPoint ss = RectCenter(g.source);
    const double gs = Lerp(kStartScale, 1.0, a);
    const CGPoint to = CGPointMake(Lerp(ss.x, cs.x, a), Lerp(ss.y, cs.y, a));
    const SlatePeekAffine cardAf = expand.then({gs, to.x - gs * cs.x, to.y - gs * cs.y});
    f.card = cardAf;
    f.page = base.then(cardAf);
    f.shownPage = f.page.apply(g.page);
    const double ec = ClampUnit(e);
    const double presenceAlpha = a < 0.35 ? std::max(0.0, a) / 0.35 : 1.0;
    const double pinchAlpha = mv < 0.0 ? ClampUnit(1.0 + 1.6 * mv) : 1.0;
    const double fv = fadeValue(now);
    f.cardAlpha = ClampUnit(presenceAlpha * pinchAlpha * fv + alphaResidual * warp.value);
    f.chromeAlpha = ClampUnit(1.0 - 1.6 * ec);
    f.scrimAlpha = ClampUnit(ClampUnit(a) * (mv >= 0.0 ? (1.0 - ec) : ClampUnit(1.0 + 2.0 * mv)) * fv + scrimResidual * warp.value);
    if (reduce && phase == PeekPhase::Promoting) {
      const double p = ClampUnit((now - fadeStart) / kFadeSeconds);
      f.cardAlpha = 1.0;
      f.chromeAlpha = 0.0;
      f.scrimAlpha = 1.0 - p;
    }
    f.topRadius = Lerp(g.restRadius, g.tabTopRadius, ec);
    f.bottomRadius = Lerp(g.restRadius, g.tabBottomRadius, ec);
    if (warp.value > 1e-4 && residual.size() == (size_t)((kMeshRows + 1) * (kMeshCols + 1))) {
      const auto restPts = restGrid();
      const double w = warp.value;
      f.from.resize(restPts.size());
      f.to.resize(restPts.size());
      for (size_t i = 0; i < restPts.size(); ++i) {
        f.from[i] = cardAf.apply(restPts[i]);
        f.to[i] = cardAf.apply(CGPointMake(restPts[i].x + residual[i].x * w,
                                           restPts[i].y + residual[i].y * w));
      }
      f.residual = w;
    }
    return f;
  }

  void commit(const SlatePeekFrame &f, double now) {
    committed = f;
    committedAt = now;
    hasCommitted = true;
  }

 private:
  void startEntrance(double now) {
    phase = PeekPhase::Entering;
    if (reduce) {
      entrance = PeekEntrance::Fade;
      fadeFrom = 0.0;
      fadeTo = 1.0;
      fadeStart = now;
    } else if (canWarp && geometry.valid()) {
      entrance = PeekEntrance::Genie;
      genieStart = now;
    } else {
      entrance = PeekEntrance::Affine;
      presence.jump(0.0);
      presence.aim(1.0, 0.24);
    }
  }

  void freeze(double now) {
    if (phase != PeekPhase::Entering || entrance != PeekEntrance::Genie) return;
    const double at = hasCommitted ? committedAt : now;
    const double t = at - genieStart;
    const auto restPts = restGrid();
    const auto aways = rowAways(geometry.card, t, true);
    const std::vector<CGPoint> src = (hasCommitted && committed.to.size() == restPts.size())
      ? committed.to
      : genieGrid(geometry.card, aways);
    residual.resize(restPts.size());
    for (size_t i = 0; i < restPts.size(); ++i) {
      residual[i] = CGPointMake(src[i].x - restPts[i].x, src[i].y - restPts[i].y);
    }
    alphaResidual = (hasCommitted ? committed.cardAlpha : 1.0) - 1.0;
    scrimResidual = (hasCommitted ? committed.scrimAlpha : (1.0 - SlatePeekSpring::remaining(t, kScrimResponse))) - 1.0;
    clock = at;
    const double step = 1.0 / 240.0;
    const auto earlier = rowAways(geometry.card, std::max(0.0, t - step), true);
    double total = 0.0, prevTotal = 0.0;
    for (double v : aways) total += v;
    for (double v : earlier) prevTotal += v;
    const double rate = total > 1e-6 ? (total - prevTotal) / step / total : 0.0;
    warp.jump(1.0);
    warp.velocity = rate;
    warp.aim(0.0, 0.22);
    entrance = PeekEntrance::Affine;
    presence.jump(1.0);
  }

  void startGenieClose(const SlatePeekFrame &shown, double now) {
    const auto restPts = restGrid();
    closeCard = shown.card;
    closeFrom.resize(restPts.size());
    for (size_t i = 0; i < restPts.size(); ++i) closeFrom[i] = closeCard.apply(restPts[i]);
    const auto &presented = (shown.to.size() == restPts.size()) ? shown.to : closeFrom;
    closeOffsets.resize(restPts.size());
    for (size_t i = 0; i < restPts.size(); ++i) {
      closeOffsets[i] = CGPointMake(presented[i].x - closeFrom[i].x, presented[i].y - closeFrom[i].y);
    }
    closeAlpha = shown.cardAlpha;
    closeScrim = shown.scrimAlpha;
    closeChrome = shown.chromeAlpha;
    closeStart = now;
    warp.jump(0.0);
    clearResidual();
  }

  CGRect targetRect(CGRect c) const {
    const CGRect s = geometry.source;
    const CGFloat w = std::max(s.size.width, c.size.width * (CGFloat)kNeckWidthFraction);
    return CGRectMake(CGRectGetMidX(s) - w * 0.5, s.origin.y, w, s.size.height);
  }

  static double staggerFor(CGRect c, CGRect s) {
    const double lift = 1.0 - 2.0 * ClampUnit((CGRectGetMidY(s) - c.origin.y) / std::max((double)c.size.height, 1.0));
    return lift >= 0.0 ? lift : kBottomLinkStagger * lift;
  }

  static double rowResponse(double k, double stagger, double base) {
    const double up = 1.0 - k;
    const double n = stagger < 0.0 ? (1.0 - std::sqrt(std::max(0.0, 1.0 - up))) : std::sqrt(std::max(0.0, up));
    return base * (1.0 - 0.5 * stagger + stagger * n);
  }

  std::vector<double> rowAways(CGRect c, double t, bool opening) const {
    const double g = staggerFor(c, geometry.source) * (opening ? 1.0 : -1.0);
    const double base = opening ? kGenieOpenResponse : kGenieCloseResponse;
    std::vector<double> out(kMeshRows + 1);
    for (int r = 0; r <= kMeshRows; ++r) {
      const double left = SlatePeekSpring::remaining(t, rowResponse((double)r / (double)kMeshRows, g, base));
      out[(size_t)r] = opening ? left : (1.0 - left);
    }
    return out;
  }

  bool genieSettled(double t, bool opening) const {
    const CGRect c = geometry.card;
    const auto rows = rowAways(c, t, opening);
    const double span = std::max({(double)c.size.width, (double)c.size.height, 1.0});
    if (opening) {
      double mx = 0.0;
      for (double v : rows) mx = std::max(mx, v);
      return mx * span <= kRestWithin;
    }
    double mn = 1.0;
    for (double v : rows) mn = std::min(mn, v);
    return (1.0 - mn) * span <= kRestWithin;
  }

  std::vector<CGPoint> genieGrid(CGRect c, const std::vector<double> &aways) const {
    const CGRect t = targetRect(c);
    std::vector<double> ys(kMeshRows + 1);
    for (int r = 0; r <= kMeshRows; ++r) {
      const double k = (double)r / (double)kMeshRows;
      ys[(size_t)r] = Lerp(c.origin.y + k * c.size.height, t.origin.y + k * t.size.height, aways[(size_t)r]);
      if (r > 0 && ys[(size_t)r] < ys[(size_t)(r - 1)]) ys[(size_t)r] = ys[(size_t)(r - 1)];
    }
    std::vector<CGPoint> pts;
    pts.reserve((size_t)((kMeshRows + 1) * (kMeshCols + 1)));
    for (int r = 0; r <= kMeshRows; ++r) {
      for (int j = 0; j <= kMeshCols; ++j) {
        const double u = (double)j / (double)kMeshCols;
        pts.push_back(CGPointMake(Lerp(c.origin.x + u * c.size.width, t.origin.x + u * t.size.width, aways[(size_t)r]),
                                  ys[(size_t)r]));
      }
    }
    return pts;
  }

  std::vector<CGPoint> restGrid() const {
    const CGRect c = geometry.card;
    std::vector<CGPoint> pts;
    pts.reserve((size_t)((kMeshRows + 1) * (kMeshCols + 1)));
    for (int r = 0; r <= kMeshRows; ++r) {
      const double k = (double)r / (double)kMeshRows;
      for (int j = 0; j <= kMeshCols; ++j) {
        const double u = (double)j / (double)kMeshCols;
        pts.push_back(CGPointMake(c.origin.x + u * c.size.width, c.origin.y + k * c.size.height));
      }
    }
    return pts;
  }

  double fadeValue(double now) const {
    const double p = ClampUnit((now - fadeStart) / kFadeSeconds);
    return Lerp(fadeFrom, fadeTo, p);
  }

  void snapOpen(double now) {
    phase = PeekPhase::Open;
    m.jump(0.0);
    presence.jump(1.0);
    warp.jump(0.0);
    clearResidual();
    fadeFrom = 1.0;
    fadeTo = 1.0;
    fadeStart = now;
  }

  void finish(PeekOutcome res) {
    phase = PeekPhase::Finished;
    outcome = res;
  }

  void clearResidual() {
    residual.clear();
    alphaResidual = 0.0;
    scrimResidual = 0.0;
  }
};

static CGPathRef CreateRoundedRectPath(CGRect r, double topR, double bottomR, double height, bool topDown) {
  const CGRect rect = topDown ? r : CGRectMake(r.origin.x, height - CGRectGetMaxY(r), r.size.width, r.size.height);
  const double limit = std::min((double)rect.size.width, (double)rect.size.height) * 0.5;
  const double t = std::min(std::max(topR, 0.0), limit);
  const double b = std::min(std::max(bottomR, 0.0), limit);
  const CGFloat minX = CGRectGetMinX(rect), maxX = CGRectGetMaxX(rect);
  const CGFloat upper = topDown ? CGRectGetMinY(rect) : CGRectGetMaxY(rect);
  const CGFloat lower = topDown ? CGRectGetMaxY(rect) : CGRectGetMinY(rect);
  const CGFloat towardLower = topDown ? 1.0 : -1.0;
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathMoveToPoint(path, nullptr, minX + t, upper);
  CGPathAddLineToPoint(path, nullptr, maxX - t, upper);
  CGPathAddQuadCurveToPoint(path, nullptr, maxX, upper, maxX, upper + towardLower * t);
  CGPathAddLineToPoint(path, nullptr, maxX, lower - towardLower * b);
  CGPathAddQuadCurveToPoint(path, nullptr, maxX, lower, maxX - b, lower);
  CGPathAddLineToPoint(path, nullptr, minX + b, lower);
  CGPathAddQuadCurveToPoint(path, nullptr, minX, lower, minX, lower - towardLower * b);
  CGPathAddLineToPoint(path, nullptr, minX, upper + towardLower * t);
  CGPathAddQuadCurveToPoint(path, nullptr, minX, upper, minX + t, upper);
  CGPathCloseSubpath(path);
  return path;
}

typedef void (*SlateSetWindowLocationFn)(CGEventRef, CGPoint);
static SlateSetWindowLocationFn GetSetWindowLocationFn(void) {
  static SlateSetWindowLocationFn fn = nullptr;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    fn = (SlateSetWindowLocationFn)dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
  });
  return fn;
}

static NSImage *PeekSymbol(NSString *name, CGFloat pt, NSFontWeight weight) {
  if (@available(macOS 11.0, *)) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (img) {
      NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
      return [img imageWithSymbolConfiguration:cfg] ?: img;
    }
  }
  return nil;
}

} // namespace

// MARK: - Quiet Hover Action Button for Peek Header

@interface SlatePeekIconButton : NSButton
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL destructiveHover;
@property (nonatomic, strong) NSTrackingArea *hoverArea;
@end

@implementation SlatePeekIconButton
- (instancetype)initWithSymbol:(NSString *)symbol toolTip:(NSString *)tip target:(id)target action:(SEL)action {
  if (self = [super initWithFrame:NSMakeRect(0, 0, 26, 26)]) {
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.imagePosition = NSImageOnly;
    self.image = PeekSymbol(symbol, 12.0, NSFontWeightMedium);
    self.imageScaling = NSImageScaleProportionallyDown;
    self.toolTip = tip;
    self.target = target;
    self.action = action;
    self.refusesFirstResponder = YES;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 7.0;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    [self syncLook];
  }
  return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
  self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                                  owner:self
                                               userInfo:nil];
  [self addTrackingArea:self.hoverArea];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self syncLook]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self syncLook]; }
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [self syncLook];
}
- (void)syncLook {
  if (!self.enabled) {
    self.contentTintColor = [NSColor.labelColor colorWithAlphaComponent:0.25];
    self.layer.backgroundColor = NSColor.clearColor.CGColor;
    return;
  }
  if (self.hovered) {
    self.contentTintColor = NSColor.labelColor;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.09].CGColor;
  } else {
    self.contentTintColor = [NSColor.labelColor colorWithAlphaComponent:0.72];
    self.layer.backgroundColor = NSColor.clearColor.CGColor;
  }
}
@end

// MARK: - Clickable Scrim View

@interface SlatePeekScrimView : NSView
@property (nonatomic, copy) dispatch_block_t onClick;
@property (nonatomic, assign) BOOL hitsOnlyWhenShown;
@end

@implementation SlatePeekScrimView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (NSView *)hitTest:(NSPoint)point {
  if (self.hitsOnlyWhenShown && self.layer && self.layer.opacity < 0.01f) return nil;
  return [super hitTest:point];
}
- (void)mouseDown:(NSEvent *)event {
  (void)event;
  if (self.onClick) self.onClick();
}
@end

// MARK: - Flipped Layer Container

@interface SlatePeekLayerView : NSView
@property (nonatomic, assign) BOOL hitsOnlyWhenShown;
- (BOOL)isTopDownLayout;
@end

@implementation SlatePeekLayerView
- (BOOL)isFlipped { return YES; }
- (BOOL)isTopDownLayout {
  NSView *child = self.subviews.firstObject;
  CALayer *childLayer = child.layer;
  if (child && childLayer) {
    const CGFloat h = NSHeight(self.bounds);
    const CGFloat asView = fabs(CGRectGetMinY(childLayer.frame) - NSMinY(child.frame));
    const CGFloat asFlipped = fabs(CGRectGetMinY(childLayer.frame) - (h - NSMaxY(child.frame)));
    return asView <= asFlipped;
  }
  return self.layer ? self.layer.isGeometryFlipped : YES;
}
- (NSView *)hitTest:(NSPoint)point {
  if (self.hitsOnlyWhenShown) {
    float opacity = 1.0f;
    for (NSView *v = self; v && ![v isKindOfClass:[SlatePeekStage class]]; v = v.superview) {
      if (v.layer) opacity *= v.layer.opacity;
    }
    if (opacity < 0.01f) return nil;
  }
  return [super hitTest:point];
}
@end

// Weak trampoline so WKUserContentController never retains SlatePeekStage.
@interface SlatePeekScriptProxy : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) id<WKScriptMessageHandler> target;
@end

@implementation SlatePeekScriptProxy
- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
  [self.target userContentController:userContentController didReceiveScriptMessage:message];
}
@end

// MARK: - DisplayLink Trampoline

@interface SlatePeekDisplayLinkTarget : NSObject
@property (nonatomic, weak) id owner;
@property (nonatomic, assign) SEL selector;
@end

@implementation SlatePeekDisplayLinkTarget
- (void)step:(id)sender {
  (void)sender;
  id target = self.owner;
  if (target && self.selector) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [target performSelector:self.selector];
#pragma clang diagnostic pop
  }
}
@end

// MARK: - SlatePeekStage

@interface SlatePeekStage () <WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler> {
  SlatePeekMotion _motion;
  SlatePeekFrame _lastFrame;
  BOOL _hasSourcePoint;
  NSPoint _sourcePoint;
  BOOL _meshShown;
  BOOL _meshFailed;
  BOOL _promoteAsSplit;
  BOOL _pressInPage;
  BOOL _hasPressMapping;
  SlatePeekAffine _pressMapping;
  double _lastLinkTick;
  double _magnifyTotal;
  BOOL _magnifyActive;
  BOOL _observingWebView;
  BOOL _scriptHandlersAttached;
  NSPoint _routedPoint;
  NSTimeInterval _routedTimestamp;
  BOOL _hasRoutedEvent;
}

@property (nonatomic, strong, readwrite, nullable) WKWebView *webView;
@property (nonatomic, copy, readwrite, nullable) NSString *currentURL;
@property (nonatomic, copy, readwrite, nullable) NSString *currentTitle;

@property (nonatomic, strong) SlatePeekScrimView *scrimView;
@property (nonatomic, strong) SlatePeekLayerView *cardContainer;
@property (nonatomic, strong) SlatePeekLayerView *chromeContainer;
@property (nonatomic, strong) SlatePeekLayerView *pageContainer;
@property (nonatomic, strong) CAShapeLayer *pageMask;

@property (nonatomic, strong) SlatePeekLayerView *cardChromeView;
@property (nonatomic, strong) SlatePeekLayerView *headerBarView;
@property (nonatomic, strong) NSView *barDivider;
@property (nonatomic, strong) CALayer *progressLayer;
@property (nonatomic, strong) SlatePeekIconButton *backBtn;
@property (nonatomic, strong) SlatePeekIconButton *forwardBtn;
@property (nonatomic, strong) SlatePeekIconButton *reloadBtn;
@property (nonatomic, strong) NSImageView *faviconView;
@property (nonatomic, strong) NSTextField *hostLabel;
@property (nonatomic, strong) SlatePeekIconButton *linkCopyBtn;
@property (nonatomic, strong) SlatePeekIconButton *splitBtn;
@property (nonatomic, strong) SlatePeekIconButton *expandBtn;
@property (nonatomic, strong) SlatePeekIconButton *closeBtn;
@property (nonatomic, strong, nullable) SlateFaviconRequest *faviconRequest;
@property (nonatomic, strong, nullable) SlatePeekScriptProxy *scriptProxy;

@property (nonatomic, strong, nullable) id displayLink;
@property (nonatomic, strong, nullable) NSTimer *backupTimer;
@property (nonatomic, strong, nullable) id inputMonitor;
@property (nonatomic, strong, nullable) id magnifyMonitor;
@property (nonatomic, assign) BOOL splitFull;

@end

@implementation SlatePeekStage

- (instancetype)initWithFrame:(NSRect)frame {
  if (self = [super initWithFrame:frame]) {
    self.wantsLayer = YES;
    self.hidden = YES;
    self.plateCornerRadius = 10.0;

    self.scrimView = [[SlatePeekScrimView alloc] initWithFrame:self.bounds];
    self.scrimView.wantsLayer = YES;
    self.scrimView.hitsOnlyWhenShown = YES;
    __weak SlatePeekStage *weakSelf = self;
    self.scrimView.onClick = ^{
      [weakSelf dismissAnimated:YES];
    };
    [self addSubview:self.scrimView];

    self.cardContainer = [[SlatePeekLayerView alloc] initWithFrame:self.bounds];
    self.cardContainer.wantsLayer = YES;
    [self addSubview:self.cardContainer];

    self.chromeContainer = [[SlatePeekLayerView alloc] initWithFrame:self.bounds];
    self.chromeContainer.wantsLayer = YES;
    self.chromeContainer.hitsOnlyWhenShown = YES;
    [self.cardContainer addSubview:self.chromeContainer];

    self.pageContainer = [[SlatePeekLayerView alloc] initWithFrame:self.bounds];
    self.pageContainer.wantsLayer = YES;
    self.pageMask = [CAShapeLayer layer];
    self.pageMask.fillColor = NSColor.blackColor.CGColor;
    self.pageContainer.layer.mask = self.pageMask;
    [self.cardContainer addSubview:self.pageContainer];

    [self buildCardChrome];
    [self updateChromeAppearance];
  }
  return self;
}

- (void)dealloc {
  [self stopTicking];
  [self removeMonitors];
  [self detachScriptHandlers];
  [self detachWebViewObserving];
}

- (BOOL)isFlipped { return YES; }

- (BOOL)isActive {
  return !self.hidden && _motion.phase != PeekPhase::Idle && _motion.phase != PeekPhase::Finished;
}

- (void)buildCardChrome {
  self.cardChromeView = [[SlatePeekLayerView alloc] initWithFrame:NSZeroRect];
  self.cardChromeView.wantsLayer = YES;
  self.cardChromeView.layer.cornerRadius = kCardCornerRadius;
  if (@available(macOS 11.0, *)) self.cardChromeView.layer.cornerCurve = kCACornerCurveContinuous;
  self.cardChromeView.layer.shadowColor = NSColor.blackColor.CGColor;
  self.cardChromeView.layer.shadowOpacity = 0.36f;
  self.cardChromeView.layer.shadowRadius = 24.0;
  self.cardChromeView.layer.shadowOffset = CGSizeMake(0.0, -8.0);
  [self.chromeContainer addSubview:self.cardChromeView];

  // Mesh-safe native header bar (avoids NSVisualEffectView glitches under CAMeshTransform).
  self.headerBarView = [[SlatePeekLayerView alloc] initWithFrame:NSZeroRect];
  self.headerBarView.wantsLayer = YES;
  self.headerBarView.layer.cornerRadius = kCardCornerRadius;
  self.headerBarView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  if (@available(macOS 11.0, *)) self.headerBarView.layer.cornerCurve = kCACornerCurveContinuous;
  self.headerBarView.layer.masksToBounds = YES;
  [self.cardChromeView addSubview:self.headerBarView];

  self.barDivider = [[NSView alloc] initWithFrame:NSZeroRect];
  self.barDivider.wantsLayer = YES;
  [self.headerBarView addSubview:self.barDivider];

  self.progressLayer = [CALayer layer];
  self.progressLayer.opacity = 0.0f;
  [self.headerBarView.layer addSublayer:self.progressLayer];

  self.backBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"chevron.left" toolTip:@"Back (⌘[)" target:self action:@selector(goBack)];
  self.backBtn.enabled = NO;
  self.forwardBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"chevron.right" toolTip:@"Forward (⌘])" target:self action:@selector(goForward)];
  self.forwardBtn.enabled = NO;
  self.reloadBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"arrow.clockwise" toolTip:@"Reload (⌘R)" target:self action:@selector(reloadPage)];

  self.faviconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 14, 14)];
  self.faviconView.imageScaling = NSImageScaleProportionallyDown;
  self.faviconView.image = PeekSymbol(@"globe", 11.5, NSFontWeightRegular);
  self.faviconView.contentTintColor = NSColor.secondaryLabelColor;

  self.hostLabel = [NSTextField labelWithString:@"Peek"];
  self.hostLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
  self.hostLabel.textColor = [NSColor.labelColor colorWithAlphaComponent:0.86];
  self.hostLabel.lineBreakMode = NSLineBreakByTruncatingTail;

  self.linkCopyBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"link" toolTip:@"Copy Link" target:self action:@selector(copyCurrentURL)];
  self.splitBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"rectangle.split.2x1" toolTip:@"Open in Split View (⌥⌘O)" target:self action:@selector(promoteToSplit)];
  self.expandBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"arrow.up.left.and.arrow.down.right" toolTip:@"Open as Tab (⌘O)" target:self action:@selector(promoteToTab)];
  self.closeBtn = [[SlatePeekIconButton alloc] initWithSymbol:@"xmark" toolTip:@"Close Peek (Esc)" target:self action:@selector(closeClicked:)];

  [self.headerBarView addSubview:self.backBtn];
  [self.headerBarView addSubview:self.forwardBtn];
  [self.headerBarView addSubview:self.reloadBtn];
  [self.headerBarView addSubview:self.faviconView];
  [self.headerBarView addSubview:self.hostLabel];
  [self.headerBarView addSubview:self.linkCopyBtn];
  [self.headerBarView addSubview:self.splitBtn];
  [self.headerBarView addSubview:self.expandBtn];
  [self.headerBarView addSubview:self.closeBtn];
}

- (void)updateChromeAppearance {
  const BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                      isEqualToString:NSAppearanceNameDarkAqua];
  self.scrimView.layer.backgroundColor = [NSColor.blackColor colorWithAlphaComponent:dark ? 0.45 : 0.24].CGColor;
  self.scrimView.layer.cornerRadius = self.plateCornerRadius;
  if (@available(macOS 11.0, *)) self.scrimView.layer.cornerCurve = kCACornerCurveContinuous;

  NSColor *cardBg = dark ? [NSColor colorWithCalibratedRed:0.12 green:0.12 blue:0.13 alpha:1.0]
                         : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
  NSColor *barBg = dark ? [NSColor colorWithCalibratedRed:0.15 green:0.15 blue:0.165 alpha:1.0]
                        : [NSColor colorWithCalibratedRed:0.955 green:0.95 blue:0.94 alpha:1.0];
  self.cardChromeView.layer.backgroundColor = cardBg.CGColor;
  self.cardChromeView.layer.borderWidth = 0.75;
  self.cardChromeView.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:dark ? 0.18 : 0.12].CGColor;
  self.cardChromeView.layer.shadowOpacity = dark ? 0.52f : 0.24f;

  self.headerBarView.layer.backgroundColor = barBg.CGColor;
  self.barDivider.layer.backgroundColor = [NSColor.separatorColor colorWithAlphaComponent:dark ? 0.35 : 0.22].CGColor;
  NSColor *accent = self.chromeAccentColor ?: NSColor.controlAccentColor;
  self.progressLayer.backgroundColor = accent.CGColor;

  [self.backBtn syncLook];
  [self.forwardBtn syncLook];
  [self.reloadBtn syncLook];
  [self.linkCopyBtn syncLook];
  [self.splitBtn syncLook];
  [self.expandBtn syncLook];
  [self.closeBtn syncLook];
}

- (void)layoutChromeForCardRect:(CGRect)cardRect {
  self.cardChromeView.frame = cardRect;
  const CGFloat w = CGRectGetWidth(cardRect);
  self.headerBarView.frame = NSMakeRect(0.0, 0.0, w, kPeekBarHeight);
  self.barDivider.frame = NSMakeRect(0.0, kPeekBarHeight - 0.5, w, 0.5);

  const CGFloat btnY = round((kPeekBarHeight - 26.0) * 0.5);
  self.backBtn.frame = NSMakeRect(10.0, btnY, 26.0, 26.0);
  self.forwardBtn.frame = NSMakeRect(38.0, btnY, 26.0, 26.0);
  self.reloadBtn.frame = NSMakeRect(66.0, btnY, 26.0, 26.0);

  CGFloat rx = w - 10.0 - 26.0;
  self.closeBtn.frame = NSMakeRect(rx, btnY, 26.0, 26.0); rx -= 30.0;
  self.expandBtn.frame = NSMakeRect(rx, btnY, 26.0, 26.0); rx -= 30.0;
  self.splitBtn.frame = NSMakeRect(rx, btnY, 26.0, 26.0); rx -= 30.0;
  self.linkCopyBtn.frame = NSMakeRect(rx, btnY, 26.0, 26.0);

  const CGFloat leftEdge = 100.0;
  const CGFloat rightEdge = rx - 10.0;
  const CGFloat labelRoom = MAX(40.0, rightEdge - leftEdge);
  self.faviconView.frame = NSMakeRect(leftEdge, round((kPeekBarHeight - 14.0) * 0.5), 14.0, 14.0);
  self.hostLabel.frame = NSMakeRect(leftEdge + 20.0, round((kPeekBarHeight - 16.0) * 0.5), MAX(20.0, labelRoom - 20.0), 16.0);
}

- (SlatePeekGeometry)computeGeometry {
  SlatePeekGeometry g;
  const CGFloat w = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  if (w < 20.0 || h < 20.0) return g;

  const CGFloat pageTop = MAX(0.0, self.contentTopOffset);
  g.stage = CGSizeMake(w, h);
  g.page = CGRectMake(0.0, pageTop, w, MAX(1.0, h - pageTop));

  const CGFloat ix = MAX(kMinInset, round(w * kInsetFraction));
  const CGFloat iy = MAX(kMinInset, round(h * kInsetFraction));
  const CGFloat roomW = MAX(1.0, w - 2.0 * ix - 2.0 * kCardPadding);
  const CGFloat roomH = MAX(1.0, h - 2.0 * iy - kPeekBarHeight - kCardPadding);
  const CGFloat k = MAX(0.05, MIN(MIN(roomW / g.page.size.width, roomH / g.page.size.height), 1.0));
  const CGSize restSize = CGSizeMake(g.page.size.width * k, g.page.size.height * k);
  const CGFloat cardW = restSize.width + 2.0 * kCardPadding;
  const CGFloat cardH = restSize.height + kPeekBarHeight + kCardPadding;

  g.card = CGRectMake(round((w - cardW) * 0.5), round((h - cardH) * 0.5), cardW, cardH);
  g.rest = CGRectMake(g.card.origin.x + kCardPadding, g.card.origin.y + kPeekBarHeight, restSize.width, restSize.height);

  const CGPoint at = _hasSourcePoint ? _sourcePoint : RectCenter(g.card);
  const CGFloat sx = MIN(MAX(at.x - kSourceWidth * 0.5, 0.0), MAX(0.0, w - kSourceWidth));
  const CGFloat sy = MIN(MAX(at.y - kSourceHeight * 0.5, 0.0), MAX(0.0, h - kSourceHeight));
  g.source = CGRectMake(sx, sy, kSourceWidth, kSourceHeight);

  g.restRadius = kCardCornerRadius - kCardPadding;
  g.tabTopRadius = (pageTop > 0.0) ? 0.0 : self.plateCornerRadius;
  g.tabBottomRadius = self.plateCornerRadius;
  return g;
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  self.scrimView.frame = self.bounds;
  self.cardContainer.frame = self.bounds;
  self.chromeContainer.frame = self.cardContainer.bounds;
  self.pageContainer.frame = self.cardContainer.bounds;
  if (!self.hidden) {
    SlatePeekGeometry g = [self computeGeometry];
    if (g.valid()) {
      _motion.setGeometry(g, CACurrentMediaTime());
      [self layoutChromeForCardRect:g.card];
      if (self.webView) self.webView.frame = g.page;
      [self renderAt:CACurrentMediaTime()];
      [self deliverIfFinished];
    }
  }
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateChromeAppearance];
}

// MARK: - Present / Dismiss / Promote

- (void)presentWebView:(WKWebView *)webView
                   url:(NSString *)url
         atStagePoint:(NSPoint)sourceStagePoint
       hasSourcePoint:(BOOL)hasSourcePoint
          sourceTabId:(uint64_t)sourceTabId
            incognito:(BOOL)incognito
             splitFull:(BOOL)splitFull {
  if (!webView || !url.length) return;

  // Tear down any previous Peek cleanly before opening the replacement.
  [self stopTicking];
  [self clearMesh];
  [self detachScriptHandlers];
  [self detachWebViewObserving];
  if (self.webView && self.webView != webView) {
    self.webView.navigationDelegate = nil;
    self.webView.UIDelegate = nil;
    [self.webView removeFromSuperview];
  }

  self.webView = webView;
  self.currentURL = url;
  self.currentTitle = url;
  self.sourceTabId = sourceTabId;
  self.sourceIncognito = incognito;
  self.splitFull = splitFull;
  self.splitBtn.enabled = !splitFull;
  _hasSourcePoint = hasSourcePoint;
  _sourcePoint = sourceStagePoint;
  _promoteAsSplit = NO;
  _pressInPage = NO;
  _hasPressMapping = NO;
  _magnifyActive = NO;
  _magnifyTotal = 0.0;
  _meshFailed = NO;

  self.hidden = NO;
  [self updateChromeAppearance];
  [self updateBreadcrumbForURL:url];

  SlatePeekGeometry g = [self computeGeometry];
  [self layoutChromeForCardRect:g.card];

  webView.translatesAutoresizingMaskIntoConstraints = YES;
  webView.autoresizingMask = NSViewNotSizable;
  webView.frame = g.page;
  webView.navigationDelegate = self;
  webView.UIDelegate = self;
  if ([webView isKindOfClass:[SlateSwipeWebView class]]) {
    SlateSwipeWebView *swv = (SlateSwipeWebView *)webView;
    swv.peekMode = YES;
    __weak SlatePeekStage *weakSelf = self;
    swv.onPeekContextLink = ^(NSString *peekUrl, NSPoint screenPt) {
      (void)screenPt;
      SlatePeekStage *s = weakSelf;
      if (!s || !peekUrl.length) return;
      NSURL *u = [NSURL URLWithString:peekUrl];
      if (u) {
        u = [SlatePrivacySecurity sanitizedURLForNavigation:u];
        [s.webView loadRequest:[NSURLRequest requestWithURL:u]];
      }
    };
  }
  [self.pageContainer addSubview:webView];
  [self attachScriptHandlers];
  [self attachWebViewObserving];

  // Start loading AFTER webView has exact tab-sized frame, delegates, and KVO attached
  // so frame 1 lays out at exact tab width/height with zero reflow on promotion.
  if (!webView.URL || [webView.URL.absoluteString isEqualToString:@"about:blank"]) {
    NSURL *nsUrl = [NSURL URLWithString:url];
    if (nsUrl) {
      nsUrl = [SlatePrivacySecurity sanitizedURLForNavigation:nsUrl];
      [webView loadRequest:[NSURLRequest requestWithURL:nsUrl]];
    }
  }

  const double now = CACurrentMediaTime();
  _motion.reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  _motion.canWarp = ([SlatePeekMesh unavailableReason] == nil);
  _motion.geometry = SlatePeekGeometry{};
  _motion.setGeometry(g, now);
  _motion.begin(now);
  // Wait briefly (up to kReadyTimeout = 140ms) for didCommitNavigation / first paint,
  // or start immediately if already committed.
  if (webView.URL && ![webView.URL.absoluteString isEqualToString:@"about:blank"] && webView.estimatedProgress > 0.15) {
    _motion.markReady(now);
  }

  [self installMonitors];
  [self renderAt:now];
  [self startTicking];
}

- (void)dismissAnimated:(BOOL)animated {
  if (!self.isActive) return;
  const double now = CACurrentMediaTime();
  if (!animated) {
    _motion.cancel();
    [self finishTeardownCallingClosed:YES];
    return;
  }
  if (_motion.close(now)) {
    [self renderAt:now];
    [self deliverIfFinished];
    if (_motion.animating()) [self startTicking];
  }
}

- (void)promoteToTab {
  if (!self.isActive) return;
  _promoteAsSplit = NO;
  const double now = CACurrentMediaTime();
  if (_motion.promote(now)) {
    [self renderAt:now];
    [self deliverIfFinished];
    if (_motion.animating()) [self startTicking];
  }
}

- (void)promoteToSplit {
  if (!self.isActive || self.splitFull) return;
  _promoteAsSplit = YES;
  // Hand off directly into Split View without stretching to full tab width first.
  [self handoffPromotedWebViewAsSplit:YES];
}

- (void)closeClicked:(id)sender {
  (void)sender;
  [self dismissAnimated:YES];
}

- (void)goBack {
  if (self.webView.canGoBack) [self.webView goBack];
}

- (void)goForward {
  if (self.webView.canGoForward) [self.webView goForward];
}

- (void)reloadPage {
  if (self.webView) [self.webView reload];
}

- (void)copyCurrentURL {
  NSString *u = self.webView.URL.absoluteString ?: self.currentURL;
  if (!u.length) return;
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb clearContents];
  [pb setString:u forType:NSPasteboardTypeString];
  self.linkCopyBtn.image = PeekSymbol(@"checkmark", 12.0, NSFontWeightSemibold);
  __weak SlatePeekStage *weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(900LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    weakSelf.linkCopyBtn.image = PeekSymbol(@"link", 12.0, NSFontWeightMedium);
  });
}

// MARK: - Breadcrumb & KVO

- (void)updateBreadcrumbForURL:(NSString *)urlStr {
  NSURL *u = [NSURL URLWithString:urlStr ?: @""];
  NSString *host = u.host ?: @"";
  if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
  self.hostLabel.stringValue = host.length ? [NSString stringWithFormat:@"Peek · %@", host] : @"Peek";
  self.hostLabel.toolTip = urlStr ?: @"";

  if (!self.sourceIncognito && u && u.scheme.length && u.host.length) {
    NSMutableArray<NSURL *> *candidates = [NSMutableArray array];
    for (NSString *path in @[@"/apple-touch-icon.png", @"/favicon-32x32.png", @"/favicon.png", @"/favicon.ico"]) {
      NSURLComponents *comps = [[NSURLComponents alloc] init];
      comps.scheme = u.scheme;
      comps.host = u.host;
      comps.port = u.port;
      comps.path = path;
      if (comps.URL) [candidates addObject:comps.URL];
    }
    if (candidates.count) {
      [self.faviconRequest cancel];
      __weak SlatePeekStage *weakSelf = self;
      self.faviconRequest = [[SlateFaviconLoader sharedLoader] loadURLs:candidates
                                                                private:self.sourceIncognito
                                                             completion:^(NSData *png) {
        SlatePeekStage *s = weakSelf;
        if (!s || !png.length) return;
        NSImage *img = [[NSImage alloc] initWithData:png];
        if (!img) return;
        s.faviconView.image = img;
        s.faviconView.contentTintColor = nil;
      }];
    }
  }
}

- (void)attachScriptHandlers {
  if (_scriptHandlersAttached || !self.webView) return;
  if (@available(macOS 11.0, *)) {
    WKUserContentController *ucc = self.webView.configuration.userContentController;
    WKContentWorld *cw = [WKContentWorld defaultClientWorld];
    SlatePeekScriptProxy *proxy = [[SlatePeekScriptProxy alloc] init];
    proxy.target = self;
    self.scriptProxy = proxy;
    [ucc removeScriptMessageHandlerForName:@"slateLinkContext" contentWorld:cw];
    [ucc removeScriptMessageHandlerForName:@"slatePeek" contentWorld:cw];
    [ucc addScriptMessageHandler:proxy contentWorld:cw name:@"slateLinkContext"];
    [ucc addScriptMessageHandler:proxy contentWorld:cw name:@"slatePeek"];
    _scriptHandlersAttached = YES;
  }
}

- (void)detachScriptHandlers {
  if (!_scriptHandlersAttached || !self.webView) return;
  _scriptHandlersAttached = NO;
  if (@available(macOS 11.0, *)) {
    WKUserContentController *ucc = self.webView.configuration.userContentController;
    WKContentWorld *cw = [WKContentWorld defaultClientWorld];
    [ucc removeScriptMessageHandlerForName:@"slateLinkContext" contentWorld:cw];
    [ucc removeScriptMessageHandlerForName:@"slatePeek" contentWorld:cw];
  }
  self.scriptProxy.target = nil;
  self.scriptProxy = nil;
}

- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
  (void)userContentController;
  if (message.webView != self.webView) return;
  if ([message.name isEqualToString:@"slateLinkContext"]) {
    if (![message.body isKindOfClass:NSString.class]) return;
    NSString *href = (NSString *)message.body;
    if (href.length > 8192) return;
    if ([self.webView isKindOfClass:[SlateSwipeWebView class]]) {
      SlateSwipeWebView *swv = (SlateSwipeWebView *)self.webView;
      swv.contextLinkURL = href.length ? href : nil;
      swv.contextLinkTime = [NSDate timeIntervalSinceReferenceDate];
    }
    return;
  }
  if ([message.name isEqualToString:@"slatePeek"]) {
    if (![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *dict = (NSDictionary *)message.body;
    NSString *urlStr = [dict[@"url"] isKindOfClass:NSString.class] ? dict[@"url"] : @"";
    if (!urlStr.length || urlStr.length > 8192) return;
    NSURL *u = [NSURL URLWithString:urlStr];
    NSString *scheme = u.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
    u = [SlatePrivacySecurity sanitizedURLForNavigation:u];
    [self.webView loadRequest:[NSURLRequest requestWithURL:u]];
  }
}

- (void)attachWebViewObserving {
  if (_observingWebView || !self.webView) return;
  _observingWebView = YES;
  [self.webView addObserver:self forKeyPath:@"URL" options:NSKeyValueObservingOptionNew context:nil];
  [self.webView addObserver:self forKeyPath:@"title" options:NSKeyValueObservingOptionNew context:nil];
  [self.webView addObserver:self forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionNew context:nil];
  [self.webView addObserver:self forKeyPath:@"canGoBack" options:NSKeyValueObservingOptionNew context:nil];
  [self.webView addObserver:self forKeyPath:@"canGoForward" options:NSKeyValueObservingOptionNew context:nil];
}

- (void)detachWebViewObserving {
  if (!_observingWebView || !self.webView) return;
  _observingWebView = NO;
  @try {
    [self.webView removeObserver:self forKeyPath:@"URL"];
    [self.webView removeObserver:self forKeyPath:@"title"];
    [self.webView removeObserver:self forKeyPath:@"estimatedProgress"];
    [self.webView removeObserver:self forKeyPath:@"canGoBack"];
    [self.webView removeObserver:self forKeyPath:@"canGoForward"];
  } @catch (NSException *) {}
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
  (void)change;
  (void)context;
  if (object != self.webView) return;
  if ([keyPath isEqualToString:@"URL"]) {
    NSString *u = self.webView.URL.absoluteString;
    if (u.length) {
      self.currentURL = u;
      [self updateBreadcrumbForURL:u];
    }
  } else if ([keyPath isEqualToString:@"title"]) {
    if (self.webView.title.length) self.currentTitle = self.webView.title;
  } else if ([keyPath isEqualToString:@"canGoBack"]) {
    self.backBtn.enabled = self.webView.canGoBack;
  } else if ([keyPath isEqualToString:@"canGoForward"]) {
    self.forwardBtn.enabled = self.webView.canGoForward;
  } else if ([keyPath isEqualToString:@"estimatedProgress"]) {
    const double p = self.webView.estimatedProgress;
    const CGFloat w = NSWidth(self.headerBarView.bounds);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.progressLayer.frame = NSMakeRect(0.0, kPeekBarHeight - 2.0, w * (CGFloat)p, 2.0);
    self.progressLayer.opacity = (p > 0.02 && p < 0.995) ? 0.85f : 0.0f;
    [CATransaction commit];
    if (_motion.phase == PeekPhase::Waiting && p >= 0.15) {
      const double now = CACurrentMediaTime();
      _motion.markReady(now);
      [self renderAt:now];
      [self startTicking];
    }
  }
}

// MARK: - WKNavigationDelegate / WKUIDelegate (while peeking)

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
  (void)navigation;
  if (webView != self.webView) return;
  if (_motion.phase == PeekPhase::Waiting) {
    const double now = CACurrentMediaTime();
    _motion.markReady(now);
    [self renderAt:now];
    [self startTicking];
  }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
  (void)navigation;
  if (webView != self.webView) return;
  if (_motion.phase == PeekPhase::Waiting) {
    const double now = CACurrentMediaTime();
    _motion.markReady(now);
    [self renderAt:now];
    [self startTicking];
  }
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
  NSURL *targetUrl = navigationAction.request.URL;
  NSString *scheme = targetUrl.scheme.lowercaseString;
  if ([scheme isEqualToString:@"javascript"] || [scheme isEqualToString:@"applescript"] ||
      [scheme isEqualToString:@"terminal"] || [scheme isEqualToString:@"vbscript"] ||
      targetUrl.isFileURL) {
    decisionHandler(WKNavigationActionPolicyCancel);
    return;
  }
  if (navigationAction.navigationType == WKNavigationTypeLinkActivated &&
      (navigationAction.modifierFlags & NSEventModifierFlagCommand) != 0 &&
      ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) {
    if (self.onOpenNewTab && targetUrl.absoluteString.length) {
      self.onOpenNewTab(targetUrl.absoluteString, self.sourceIncognito);
    }
    decisionHandler(WKNavigationActionPolicyCancel);
    return;
  }
  if (navigationAction.targetFrame != nil && navigationAction.targetFrame.isMainFrame) {
    slate::WebKitShields::Shared().UpdateControllerForURL(webView.configuration.userContentController, targetUrl);
  }
  decisionHandler(WKNavigationActionPolicyAllow);
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)navigationAction
        windowFeatures:(WKWindowFeatures *)windowFeatures {
  (void)configuration;
  (void)windowFeatures;
  // Links with target="_blank" inside a Peek navigate in-place inside the Peek unless Cmd-clicked.
  NSURL *url = navigationAction.request.URL;
  if (url && ([url.scheme.lowercaseString isEqualToString:@"http"] || [url.scheme.lowercaseString isEqualToString:@"https"])) {
    if ((navigationAction.modifierFlags & NSEventModifierFlagCommand) != 0) {
      if (self.onOpenNewTab) self.onOpenNewTab(url.absoluteString, self.sourceIncognito);
    } else {
      [webView loadRequest:navigationAction.request];
    }
  }
  return nil;
}

- (void)_webView:(WKWebView *)webView getWindowFrameWithCompletionHandler:(void (^)(CGRect))completionHandler {
  if (!completionHandler) return;
  CGRect frame = webView.window ? NSRectToCGRect(webView.window.frame)
                                : CGRectMake(0.0, 0.0, MAX(NSWidth(webView.bounds), 960.0), MAX(NSHeight(webView.bounds), 720.0));
  completionHandler(frame);
}

// MARK: - DisplayLink & Render Loop

- (void)startTicking {
  if (self.displayLink || self.backupTimer) return;
  _lastLinkTick = CACurrentMediaTime();
  if (@available(macOS 14.0, *)) {
    NSScreen *screen = self.window.screen ?: NSScreen.mainScreen;
    if (screen) {
      SlatePeekDisplayLinkTarget *trampoline = [[SlatePeekDisplayLinkTarget alloc] init];
      trampoline.owner = self;
      trampoline.selector = @selector(displayLinkTick);
      CADisplayLink *link = [screen displayLinkWithTarget:trampoline selector:@selector(step:)];
      const float fps = (float)MAX(60, (int)screen.maximumFramesPerSecond);
      link.preferredFrameRateRange = CAFrameRateRangeMake(60.0f, fps, fps);
      [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
      self.displayLink = link;
    }
  }
  __weak SlatePeekStage *weakSelf = self;
  self.backupTimer = [NSTimer timerWithTimeInterval:(1.0 / 60.0) repeats:YES block:^(NSTimer *timer) {
    SlatePeekStage *s = weakSelf;
    if (!s) { [timer invalidate]; return; }
    if (!s.displayLink || (CACurrentMediaTime() - s->_lastLinkTick) > 0.04) {
      [s tickFromLink:NO];
    }
  }];
  [NSRunLoop.mainRunLoop addTimer:self.backupTimer forMode:NSRunLoopCommonModes];
}

- (void)stopTicking {
  if (self.displayLink) {
    if (@available(macOS 14.0, *)) {
      [(CADisplayLink *)self.displayLink invalidate];
    }
    self.displayLink = nil;
  }
  if (self.backupTimer) {
    [self.backupTimer invalidate];
    self.backupTimer = nil;
  }
}

- (void)displayLinkTick {
  [self tickFromLink:YES];
}

- (void)tickFromLink:(BOOL)fromLink {
  const double now = CACurrentMediaTime();
  if (fromLink) _lastLinkTick = now;
  _motion.advance(now);
  [self renderAt:now];
  [self deliverIfFinished];
  if (!_motion.animating()) [self stopTicking];
}

- (void)renderAt:(double)now {
  const SlatePeekFrame f = _motion.frame(now);
  _lastFrame = f;
  const CGFloat w = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  if (w <= 0.0 || h <= 0.0) return;

  const BOOL pageTopDown = [self.pageContainer isTopDownLayout];
  const BOOL chromeTopDown = [self.chromeContainer isTopDownLayout];
  const BOOL cardTopDown = [self.cardContainer isTopDownLayout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];

  self.scrimView.layer.opacity = (float)f.scrimAlpha;
  self.cardContainer.layer.opacity = (float)f.cardAlpha;
  self.cardContainer.layer.masksToBounds = YES;
  self.cardContainer.layer.cornerRadius = self.plateCornerRadius;
  self.chromeContainer.layer.opacity = (float)f.chromeAlpha;

  auto anchorFor = [](CALayer *layer) -> CGPoint {
    return CGPointMake(layer.bounds.origin.x + layer.anchorPoint.x * layer.bounds.size.width,
                       layer.bounds.origin.y + layer.anchorPoint.y * layer.bounds.size.height);
  };

  if (self.chromeContainer.layer) {
    self.chromeContainer.layer.sublayerTransform = f.card.layerTransform(anchorFor(self.chromeContainer.layer), h, chromeTopDown);
  }
  if (self.pageContainer.layer) {
    self.pageContainer.layer.sublayerTransform = f.page.layerTransform(anchorFor(self.pageContainer.layer), h, pageTopDown);
    self.pageMask.frame = self.pageContainer.layer.bounds;
    const double scale = std::max(f.page.s, 1e-6);
    CGPathRef path = CreateRoundedRectPath(_motion.geometry.page, f.topRadius / scale, f.bottomRadius / scale, h, pageTopDown);
    self.pageMask.path = path;
    CGPathRelease(path);
  }

  [self applyMeshForFrame:f topDown:cardTopDown pageTopDown:pageTopDown chromeTopDown:chromeTopDown now:now];
  [CATransaction commit];
  _motion.commit(_lastFrame, now);
}

- (void)applyMeshForFrame:(const SlatePeekFrame &)f
                  topDown:(BOOL)cardTopDown
              pageTopDown:(BOOL)pageTopDown
            chromeTopDown:(BOOL)chromeTopDown
                      now:(double)now {
  CALayer *layer = self.cardContainer.layer;
  if (!layer) return;
  if (!f.warping() || _meshFailed) {
    [self clearMesh];
    return;
  }
  const double w = NSWidth(self.bounds);
  const double h = NSHeight(self.bounds);
  std::vector<SlatePeekMeshPoint> pts(f.from.size());
  for (size_t i = 0; i < f.from.size(); ++i) {
    const CGPoint a = f.from[i];
    const CGPoint b = f.to[i];
    pts[i].fromX = a.x / w;
    pts[i].fromY = cardTopDown ? (a.y / h) : (1.0 - a.y / h);
    pts[i].toX = b.x / w;
    pts[i].toY = cardTopDown ? (b.y / h) : (1.0 - b.y / h);
  }
  NSString *err = [SlatePeekMesh applyToLayer:layer points:pts.data() rows:(NSUInteger)kMeshRows columns:(NSUInteger)kMeshCols];
  if (err) {
    _meshFailed = YES;
    _meshShown = NO;
    _motion.canWarp = false;
    _motion.fallBack(now);
    _lastFrame = _motion.frame(now);
    layer.opacity = (float)_lastFrame.cardAlpha;
    if (self.pageContainer.layer) {
      const CGPoint anchor = CGPointMake(self.pageContainer.layer.bounds.origin.x + self.pageContainer.layer.anchorPoint.x * self.pageContainer.layer.bounds.size.width,
                                         self.pageContainer.layer.bounds.origin.y + self.pageContainer.layer.anchorPoint.y * self.pageContainer.layer.bounds.size.height);
      self.pageContainer.layer.sublayerTransform = _lastFrame.page.layerTransform(anchor, h, pageTopDown);
    }
    if (self.chromeContainer.layer) {
      const CGPoint anchor = CGPointMake(self.chromeContainer.layer.bounds.origin.x + self.chromeContainer.layer.anchorPoint.x * self.chromeContainer.layer.bounds.size.width,
                                         self.chromeContainer.layer.bounds.origin.y + self.chromeContainer.layer.anchorPoint.y * self.chromeContainer.layer.bounds.size.height);
      self.chromeContainer.layer.sublayerTransform = _lastFrame.card.layerTransform(anchor, h, chromeTopDown);
    }
  } else {
    _meshShown = YES;
  }
}

- (void)clearMesh {
  if (!_meshShown || !self.cardContainer.layer) return;
  [SlatePeekMesh clearLayer:self.cardContainer.layer];
  _meshShown = NO;
}

- (void)handoffPromotedWebViewAsSplit:(BOOL)asSplit {
  WKWebView *handedWeb = self.webView;
  NSString *u = [self.webView.URL.absoluteString copy] ?: [self.currentURL copy] ?: @"about:blank";
  NSString *t = [self.webView.title copy] ?: [self.currentTitle copy] ?: u;
  _motion.cancel();
  [self stopTicking];
  [self removeMonitors];
  [self clearMesh];
  [self detachScriptHandlers];
  [self detachWebViewObserving];
  [self.faviconRequest cancel];
  self.faviconRequest = nil;
  if (handedWeb) {
    handedWeb.navigationDelegate = nil;
    handedWeb.UIDelegate = nil;
  }
  self.webView = nil;

  // Keep Peek visible until onPromoteToTab reparents handedWeb into the new tab host
  // in the same Core Animation transaction so there is zero flash of the source tab.
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (self.onPromoteToTab && handedWeb) {
    self.onPromoteToTab(handedWeb, u, t, asSplit);
  }
  self.hidden = YES;
  [CATransaction commit];

  [[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:NSHapticFeedbackPatternGeneric
                                                     performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

- (void)deliverIfFinished {
  const PeekOutcome result = _motion.takeOutcome();
  if (result == PeekOutcome::None) return;
  [self clearMesh];
  if (result == PeekOutcome::Closed) {
    [self finishTeardownCallingClosed:YES];
  } else if (result == PeekOutcome::Promoted) {
    [self handoffPromotedWebViewAsSplit:_promoteAsSplit];
  }
}

- (void)finishTeardownCallingClosed:(BOOL)notify {
  [self stopTicking];
  [self removeMonitors];
  [self clearMesh];
  [self detachScriptHandlers];
  [self detachWebViewObserving];
  [self.faviconRequest cancel];
  self.faviconRequest = nil;
  if (self.webView) {
    if (@available(macOS 12.0, *)) {
      [self.webView pauseAllMediaPlaybackWithCompletionHandler:nil];
      [self.webView closeAllMediaPresentationsWithCompletionHandler:nil];
    }
    [self.webView stopLoading];
    self.webView.navigationDelegate = nil;
    self.webView.UIDelegate = nil;
    [self.webView removeFromSuperview];
    self.webView = nil;
  }
  self.hidden = YES;
  if (notify && self.onClosed) self.onClosed();
}

// MARK: - Input Remapping & Pinch-to-Expand/Close Monitors

- (BOOL)mapsInput {
  if (_lastFrame.warping() || _motion.phase == PeekPhase::Waiting || _motion.phase == PeekPhase::Idle) return NO;
  return std::fabs(_lastFrame.page.s - 1.0) > 1e-6 ||
         std::fabs(_lastFrame.page.tx) > 1e-6 ||
         std::fabs(_lastFrame.page.ty) > 1e-6;
}

- (CGRect)shownCardRect {
  if (_lastFrame.warping() && !_lastFrame.to.empty()) {
    CGRect r = CGRectMake(_lastFrame.to[0].x, _lastFrame.to[0].y, 0, 0);
    for (size_t i = 1; i < _lastFrame.to.size(); ++i) {
      r = CGRectUnion(r, CGRectMake(_lastFrame.to[i].x, _lastFrame.to[i].y, 0, 0));
    }
    return r;
  }
  return _lastFrame.card.apply(_motion.geometry.card);
}

- (BOOL)ownsWindowPoint:(NSPoint)winPt {
  NSWindow *win = self.window;
  if (!win) return NO;
  NSView *content = win.contentView;
  NSView *root = content.superview ?: content;
  if (!root) return NO;
  NSView *hit = [root hitTest:[root convertPoint:winPt fromView:nil]];
  return hit && (hit == self || [hit isDescendantOf:self]);
}

- (NSView *)hitTest:(NSPoint)point {
  if (self.hidden || self.alphaValue <= 0.0 || !self.superview) return nil;
  const NSPoint p = [self convertPoint:point fromView:self.superview];
  if (!NSPointInRect(p, self.bounds)) return nil;
  if (_motion.phase == PeekPhase::Finished) return nil;
  if (_lastFrame.warping() || _motion.warpingEntrance() || _motion.phase == PeekPhase::Waiting) {
    return CGRectContainsPoint([self shownCardRect], p) ? self : ([self.scrimView hitTest:p] ?: self);
  }
  const NSPoint winPt = [self convertPoint:p toView:nil];
  NSEvent *cur = NSApp.currentEvent;
  if (_hasRoutedEvent && cur && std::fabs(cur.timestamp - _routedTimestamp) < 1e-3 &&
      std::fabs(_routedPoint.x - winPt.x) < 1.5 && std::fabs(_routedPoint.y - winPt.y) < 1.5) {
    return [self.pageContainer hitTest:p] ?: self;
  }
  if (![self mapsInput]) return [super hitTest:point];
  if (CGRectContainsPoint(_lastFrame.shownPage, p)) return [self.pageContainer hitTest:p] ?: self;
  if (CGRectContainsPoint([self shownCardRect], p)) return [self.chromeContainer hitTest:p] ?: self;
  return [self.scrimView hitTest:p] ?: self;
}

- (NSEvent *)movedEvent:(NSEvent *)event toWindowPoint:(NSPoint)winPt inWindow:(NSWindow *)win {
  switch (event.type) {
    case NSEventTypeLeftMouseDown:
    case NSEventTypeLeftMouseUp:
    case NSEventTypeLeftMouseDragged:
    case NSEventTypeRightMouseDown:
    case NSEventTypeRightMouseUp:
    case NSEventTypeRightMouseDragged:
    case NSEventTypeOtherMouseDown:
    case NSEventTypeOtherMouseUp:
    case NSEventTypeOtherMouseDragged:
    case NSEventTypeMouseMoved: {
      NSEvent *rebuilt = [NSEvent mouseEventWithType:event.type
                                            location:winPt
                                       modifierFlags:event.modifierFlags
                                           timestamp:event.timestamp
                                        windowNumber:win.windowNumber
                                             context:nil
                                         eventNumber:event.eventNumber
                                          clickCount:event.clickCount
                                            pressure:event.pressure];
      if (!rebuilt) return nil;
      CGEventRef orig = event.CGEvent;
      CGEventRef copy = rebuilt.CGEvent ? CGEventCreateCopy(rebuilt.CGEvent) : nullptr;
      if (orig && copy) {
        CGEventSetIntegerValueField(copy, kCGMouseEventButtonNumber, CGEventGetIntegerValueField(orig, kCGMouseEventButtonNumber));
        CGEventSetIntegerValueField(copy, kCGMouseEventDeltaX, CGEventGetIntegerValueField(orig, kCGMouseEventDeltaX));
        CGEventSetIntegerValueField(copy, kCGMouseEventDeltaY, CGEventGetIntegerValueField(orig, kCGMouseEventDeltaY));
        CGEventSetIntegerValueField(copy, kCGMouseEventSubtype, CGEventGetIntegerValueField(orig, kCGMouseEventSubtype));
        NSEvent *mapped = [NSEvent eventWithCGEvent:copy];
        CFRelease(copy);
        return mapped ?: rebuilt;
      }
      if (copy) CFRelease(copy);
      return rebuilt;
    }
    default: {
      CGEventRef orig = event.CGEvent;
      if (!orig) return nil;
      CGEventRef copy = CGEventCreateCopy(orig);
      if (!copy) return nil;
      const NSPoint screen = [win convertPointToScreen:winPt];
      const CGFloat top = NSScreen.screens.firstObject ? NSMaxY(NSScreen.screens.firstObject.frame) : 0.0;
      CGEventSetLocation(copy, CGPointMake(screen.x, top - screen.y));
      SlateSetWindowLocationFn setWinLoc = GetSetWindowLocationFn();
      if (setWinLoc) setWinLoc(copy, CGPointMake(winPt.x, NSHeight(win.frame) - winPt.y));
      CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointer, (int64_t)win.windowNumber);
      CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, (int64_t)win.windowNumber);
      NSEvent *mapped = [NSEvent eventWithCGEvent:copy];
      CFRelease(copy);
      return (mapped && (mapped.window == win || event.window == nil)) ? mapped : nil;
    }
  }
}

- (NSEvent *)remapEvent:(NSEvent *)event atWindowPoint:(NSPoint)winPt {
  if (!self.isActive || !self.window) return nil;
  const NSPoint p = [self convertPoint:winPt fromView:nil];

  // Clicking/scrolling over the page during Genie entrance snaps it to rest immediately so it feels instant.
  BOOL settledNow = NO;
  if ((event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown ||
       event.type == NSEventTypeOtherMouseDown || event.type == NSEventTypeScrollWheel) &&
      (_motion.phase == PeekPhase::Waiting || _motion.phase == PeekPhase::Entering)) {
    const BOOL blocked = (_motion.phase == PeekPhase::Waiting || _lastFrame.warping() || _motion.warpingEntrance());
    const CGRect hitArea = blocked ? _motion.geometry.rest : _lastFrame.shownPage;
    if (CGRectContainsPoint(hitArea, p)) {
      const double now = CACurrentMediaTime();
      _motion.settleEntrance(now);
      [self renderAt:now];
      settledNow = YES;
    }
  }

  if (![self mapsInput]) return nil;
  const BOOL insideShown = settledNow || CGRectContainsPoint(_lastFrame.shownPage, p);
  SlatePeekAffine mapping = _lastFrame.page;

  switch (event.type) {
    case NSEventTypeLeftMouseDown:
    case NSEventTypeRightMouseDown:
    case NSEventTypeOtherMouseDown:
      _pressInPage = insideShown && [self ownsWindowPoint:winPt];
      _hasPressMapping = _pressInPage && settledNow;
      if (_hasPressMapping) _pressMapping = mapping;
      if (!_pressInPage) return nil;
      break;
    case NSEventTypeLeftMouseDragged:
    case NSEventTypeRightMouseDragged:
    case NSEventTypeOtherMouseDragged:
    case NSEventTypeLeftMouseUp:
    case NSEventTypeRightMouseUp:
    case NSEventTypeOtherMouseUp:
      if (!_pressInPage) return nil;
      if (_hasPressMapping) mapping = _pressMapping;
      if (event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeRightMouseUp || event.type == NSEventTypeOtherMouseUp) {
        _pressInPage = NO;
        _hasPressMapping = NO;
      }
      break;
    default:
      if (!insideShown || ![self ownsWindowPoint:winPt]) return nil;
      break;
  }

  const NSPoint unscaledLocal = mapping.inverse().apply(p);
  const NSPoint targetWinPt = [self convertPoint:unscaledLocal toView:nil];
  NSEvent *mapped = [self movedEvent:event toWindowPoint:targetWinPt inWindow:self.window];
  if (!mapped) return nil;
  _routedPoint = mapped.window ? mapped.locationInWindow : targetWinPt;
  _routedTimestamp = mapped.timestamp;
  _hasRoutedEvent = YES;
  return mapped;
}

- (void)installMonitors {
  if (!self.inputMonitor) {
    __weak SlatePeekStage *weakSelf = self;
    const NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged |
                             NSEventMaskRightMouseDown | NSEventMaskRightMouseUp | NSEventMaskRightMouseDragged |
                             NSEventMaskOtherMouseDown | NSEventMaskOtherMouseUp | NSEventMaskOtherMouseDragged |
                             NSEventMaskMouseMoved | NSEventMaskScrollWheel;
    self.inputMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
      SlatePeekStage *s = weakSelf;
      if (!s || !s.isActive || !s.window) return event;
      NSWindow *targetWin = event.window;
      if (!targetWin) {
        for (NSWindow *w in NSApp.orderedWindows) {
          if (w.isVisible && NSPointInRect(event.locationInWindow, w.frame)) {
            targetWin = w;
            break;
          }
        }
      }
      if (targetWin != s.window) return event;
      const NSPoint loc = event.window ? event.locationInWindow : [s.window convertPointFromScreen:event.locationInWindow];
      NSEvent *mapped = [s remapEvent:event atWindowPoint:loc];
      return mapped ?: event;
    }];
  }
  if (!self.magnifyMonitor) {
    __weak SlatePeekStage *weakSelf = self;
    self.magnifyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMagnify handler:^NSEvent *(NSEvent *event) {
      SlatePeekStage *s = weakSelf;
      if (!s || !s.isActive || !s.window || (event.window && event.window != s.window)) return event;
      const NSPoint loc = event.window ? event.locationInWindow : [s.window mouseLocationOutsideOfEventStream];
      const NSPoint local = [s convertPoint:loc fromView:nil];
      const BOOL inside = CGRectContainsPoint([s shownCardRect], local) ||
                          (s->_motion.warpingEntrance() && CGRectContainsPoint(s->_motion.geometry.card, local));
      if (!s->_magnifyActive && !inside) return event;

      // Swallow pre-gesture phases inside the card so WKWebView does not start native page zoom.
      if (event.phase == NSEventPhaseMayBegin || event.phase == NSEventPhaseStationary) {
        return nil;
      }

      const double now = CACurrentMediaTime();
      if (event.phase == NSEventPhaseBegan) {
        s->_magnifyActive = YES;
        s->_magnifyTotal = event.magnification;
        if (s->_motion.gestureBegan(now)) {
          s->_motion.gestureChanged(s->_magnifyTotal, now);
          [s renderAt:now];
          [s startTicking];
        }
        return nil;
      }
      if (event.phase == NSEventPhaseChanged && s->_magnifyActive) {
        s->_magnifyTotal += event.magnification;
        s->_motion.gestureChanged(s->_magnifyTotal, now);
        [s renderAt:now];
        [s startTicking];
        return nil;
      }
      if ((event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) && s->_magnifyActive) {
        s->_magnifyActive = NO;
        s->_magnifyTotal += event.magnification;
        const int outcome = s->_motion.gestureEnded(s->_magnifyTotal, event.phase == NSEventPhaseCancelled, now);
        if (outcome == 1) s->_promoteAsSplit = NO;
        [s renderAt:now];
        [s deliverIfFinished];
        if (s->_motion.animating()) [s startTicking];
        return nil;
      }
      return event;
    }];
  }
}

- (void)removeMonitors {
  if (self.inputMonitor) {
    [NSEvent removeMonitor:self.inputMonitor];
    self.inputMonitor = nil;
  }
  if (self.magnifyMonitor) {
    [NSEvent removeMonitor:self.magnifyMonitor];
    self.magnifyMonitor = nil;
  }
  _hasRoutedEvent = NO;
  _pressInPage = NO;
  _magnifyActive = NO;
}

@end
