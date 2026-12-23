// Native AppKit omnibox card, suggestion rows, and overlay.
// Uses Core Animation layers with zero per-frame application timers.
#import "omnibox_overlay.h"
#import <QuartzCore/QuartzCore.h>

static BOOL Dark(NSAppearance* appearance) { return [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua]; }
NSColor* SlateOmniboxGround(NSAppearance* appearance) { return [NSColor colorWithWhite:Dark(appearance)?0.11:1 alpha:1]; }
NSColor* SlateOmniboxInk(NSAppearance* appearance) { return [NSColor colorWithWhite:Dark(appearance)?0.93:0.09 alpha:1]; }
NSColor* SlateOmniboxHairline(NSAppearance* appearance) { return [NSColor colorWithWhite:Dark(appearance)?0.20:0.91 alpha:1]; }
BOOL SlateOmniboxReducedMotion(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
static BOOL LightMotion(void) {
 return [NSUserDefaults.standardUserDefaults boolForKey:@"motion.light"] &&
  (NSProcessInfo.processInfo.lowPowerModeEnabled || NSProcessInfo.processInfo.thermalState>=NSProcessInfoThermalStateSerious);
}

static BOOL OnlyRemoved(NSString* from, NSString* next) {
 if(next.length>=from.length) return NO;
 NSUInteger head=0;
 while(head<next.length && [next characterAtIndex:head]==[from characterAtIndex:head]) ++head;
 NSUInteger tail=0;
 while(tail<next.length-head && [next characterAtIndex:next.length-1-tail]==[from characterAtIndex:from.length-1-tail]) ++tail;
 return head+tail>=next.length;
}

static NSUInteger CharacterCount(NSString* text) {
 __block NSUInteger count=0;
 [text enumerateSubstringsInRange:NSMakeRange(0,text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString* s, NSRange r, NSRange e, BOOL* stop) { ++count; }];
 return count;
}

@interface SlateOmniboxField : NSTextField
@property(copy) dispatch_block_t arrived;
@end
@implementation SlateOmniboxField
- (BOOL)performKeyEquivalent:(NSEvent*)event {
 NSEventModifierFlags mods=event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
 // Enter / Keypad Enter with Command, Option, or Control modifiers
 if((event.keyCode==36 || event.keyCode==76) && (mods & (NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl))) {
  id<NSTextFieldDelegate> delegate=self.delegate;
  if([delegate respondsToSelector:@selector(control:textView:doCommandBySelector:)])
   return [delegate control:self textView:(NSTextView*)self.currentEditor doCommandBySelector:@selector(insertNewline:)];
 }
 // Shift+ForwardDelete (keyCode 117) removes the highlighted visited suggestion from history
 if(event.keyCode==117 && (mods & NSEventModifierFlagShift)) {
  id delegate=self.delegate;
  if([delegate respondsToSelector:@selector(handleDeleteSelectedSuggestion)]) {
   if([(id)delegate performSelector:@selector(handleDeleteSelectedSuggestion)]) return YES;
  }
 }
 return [super performKeyEquivalent:event];
}
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; if(self.window && self.arrived) { dispatch_block_t action=self.arrived; self.arrived=nil; action(); } }
@end

@interface SlateOmniboxMicButton : NSButton
@property(nonatomic,readonly) BOOL hovered;
@property(nonatomic,copy) dispatch_block_t onHoverChange;
@end
@implementation SlateOmniboxMicButton {
 BOOL _hovered;
}
- (BOOL)hovered { return _hovered; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)resetCursorRects {
 [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)mouseEntered:(NSEvent*)event {
 (void)event; _hovered=YES;
 if(self.onHoverChange) self.onHoverChange();
}
- (void)mouseExited:(NSEvent*)event {
 (void)event; _hovered=NO;
 if(self.onHoverChange) self.onHoverChange();
}
@end

@interface SlateOmniboxCard () {
 BOOL _overPhoto;
 BOOL _photoDark;
 BOOL _refused, _deleting, _preventInline, _internalEdit;
 BOOL _showsVoiceButton;
 BOOL _voiceListening;
 NSString* _voiceStatusHint;
 NSString* _typed;
 NSString* _ending;
 NSString* _prevField;
 NSString* _scopeFrom;
 CALayer* _surface;
 CALayer* _breath;
 CALayer* _voicePulseRing;
 NSButton* _siteChip;
 SlateOmniboxMicButton* _voiceBtn;
 id _motionObserver;
}
@end
@implementation SlateOmniboxCard
- (instancetype)initWithDelegate:(id<SlateOmniboxDelegate>)delegate {
 self=[super initWithFrame:NSMakeRect(0,0,kFieldWidth,kFieldHeight)];
 if(!self) return nil;
 _delegate=delegate; _typed=@""; _prevField=@"";
 self.wantsLayer=YES; self.layer.masksToBounds=NO;
 _breath=[CALayer layer]; _breath.shadowOpacity=0.07; _breath.shadowRadius=26; _breath.shadowOffset=CGSizeZero;
 _surface=[CALayer layer]; _surface.cornerRadius=22; _surface.cornerCurve=kCACornerCurveContinuous;
 _surface.borderWidth=0.75; _surface.shadowOpacity=0.0; _surface.shadowRadius=18;
 _surface.shadowOffset=CGSizeMake(0,-4); _surface.shadowColor=NSColor.blackColor.CGColor;
 [self.layer addSublayer:_breath]; [self.layer addSublayer:_surface];
 _voicePulseRing=[CALayer layer];
 _voicePulseRing.cornerRadius=14.0;
 _voicePulseRing.hidden=YES;
 [self.layer addSublayer:_voicePulseRing];
 _field=[[SlateOmniboxField alloc] initWithFrame:NSZeroRect];
 _field.delegate=self; _field.bordered=NO; _field.drawsBackground=NO;
 _field.focusRingType=NSFocusRingTypeNone; _field.font=[NSFont systemFontOfSize:14.5 weight:NSFontWeightRegular];
 _field.lineBreakMode=NSLineBreakByClipping;
 _field.cell.usesSingleLineMode=YES; _field.cell.wraps=NO; _field.cell.scrollable=YES;
 [_field setAccessibilityLabel:@"Address or search"];
 [self addSubview:_field];
 _siteChip=[NSButton buttonWithTitle:@"" target:self action:@selector(removeSite:)];
 _siteChip.bordered=NO; _siteChip.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
 _siteChip.image=[NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:nil];
 _siteChip.imagePosition=NSImageLeading; _siteChip.imageScaling=NSImageScaleProportionallyDown;
 _siteChip.wantsLayer=YES; _siteChip.layer.cornerRadius=7; _siteChip.hidden=YES;
 _siteChip.toolTip=@"Remove site search (Backspace in an empty field)";
 [self addSubview:_siteChip];
 _voiceBtn=[[SlateOmniboxMicButton alloc] initWithFrame:NSZeroRect];
 _voiceBtn.bordered=NO;
 _voiceBtn.bezelStyle=NSBezelStyleRegularSquare;
 _voiceBtn.imagePosition=NSImageOnly;
 _voiceBtn.imageScaling=NSImageScaleProportionallyDown;
 _voiceBtn.wantsLayer=YES;
 _voiceBtn.layer.cornerRadius=15.0;
 _voiceBtn.target=self;
 _voiceBtn.action=@selector(voiceButtonClicked:);
 _voiceBtn.hidden=YES;
 _voiceBtn.toolTip=@"Voice input (Return for Google, ⇧Return for Slate AI)";
 [_voiceBtn setAccessibilityLabel:@"Voice search"];
 [self addSubview:_voiceBtn];
 __weak SlateOmniboxCard* weakSelf=self;
 _voiceBtn.onHoverChange=^{ [weakSelf applyTheme]; };
 _motionObserver=[NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) { [weakSelf applyTheme]; }];
 [self applyTheme]; return self;
}
- (void)dealloc { if(_motionObserver) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_motionObserver]; }
- (NSString*)typedText { return _ending ? (_typed ?: @"") : self.field.stringValue; }
- (BOOL)hasCompletion { return _ending.length>0; }
- (BOOL)preventInline { return _preventInline; }
- (BOOL)showsVoiceButton { return _showsVoiceButton; }
- (BOOL)voiceListening { return _voiceListening; }
- (void)setShowsVoiceButton:(BOOL)showsVoiceButton {
 _showsVoiceButton=showsVoiceButton;
 _voiceBtn.hidden=!showsVoiceButton;
 if(!showsVoiceButton && _voiceListening) [self setVoiceListening:NO statusHint:nil];
 [self applyTheme];
 self.needsLayout=YES;
}
- (void)voiceButtonClicked:(id)sender {
 (void)sender;
 if([self.delegate respondsToSelector:@selector(toggleVoiceForOmniboxCard:)]) {
  [self.delegate toggleVoiceForOmniboxCard:self];
 }
}
- (void)setVoiceListening:(BOOL)listening statusHint:(NSString*)statusHint {
 _voiceListening=listening;
 _voiceStatusHint=[statusHint copy];
 _voiceBtn.toolTip=listening ? @"Stop listening (Return for Google, ⇧Return for Slate AI)" : @"Voice input (Return for Google, ⇧Return for Slate AI)";
 [_voiceBtn setAccessibilityLabel:listening ? @"Stop voice search" : @"Voice search"];
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _voicePulseRing.hidden=!(listening && _showsVoiceButton);
 _voicePulseRing.transform=CATransform3DIdentity;
 [CATransaction commit];
 if(!listening) {
  [_voicePulseRing removeAllAnimations];
 } else if(!SlateOmniboxReducedMotion() && !LightMotion()) {
  if(![_voicePulseRing animationForKey:@"voiceIdlePulse"]) {
   CABasicAnimation* pulse=[CABasicAnimation animationWithKeyPath:@"opacity"];
   pulse.fromValue=@0.22; pulse.toValue=@0.44;
   pulse.duration=0.85; pulse.autoreverses=YES; pulse.repeatCount=HUGE_VALF;
   pulse.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
   [_voicePulseRing addAnimation:pulse forKey:@"voiceIdlePulse"];
  }
 }
 [self applyTheme];
}
- (void)setVoiceAudioLevel:(CGFloat)level {
 if(!_voiceListening || !_showsVoiceButton || !_voicePulseRing) return;
 CGFloat clamped=MAX(0.0, MIN(1.0, level));
 CGFloat scale=SlateOmniboxReducedMotion() ? 1.0 : (1.02 + clamped * 0.48);
 [CATransaction begin];
 [CATransaction setAnimationDuration:0.075];
 _voicePulseRing.transform=CATransform3DMakeScale(scale, scale, 1.0);
 [CATransaction commit];
}
- (void)setText:(NSString*)text selectAll:(BOOL)all {
 NSString* safe=text ?: @"";
 _typed=[safe copy]; _prevField=[safe copy]; _ending=nil; _deleting=NO; _preventInline=NO; _refused=NO;
 _internalEdit=YES;
 self.field.stringValue=safe;
 _internalEdit=NO;
 [self applyTheme];
 NSTextView* editor=(NSTextView*)self.field.currentEditor;
 if(editor) editor.selectedRange=all ? NSMakeRange(0,safe.length) : NSMakeRange(safe.length,0);
}
- (void)focusSelectingAll:(BOOL)all {
 if(!self.window) {
  __weak SlateOmniboxCard* weakSelf=self;
  ((SlateOmniboxField*)self.field).arrived=^{ dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf focusSelectingAll:all]; }); };
  return;
 }
 [self.window makeFirstResponder:self.field];
 NSTextView* editor=(NSTextView*)self.field.currentEditor;
 if(![editor isKindOfClass:NSTextView.class]) return;
 NSColor* ink=SlateOmniboxInk(self.effectiveAppearance);
 editor.selectedTextAttributes=@{NSBackgroundColorAttributeName:[ink colorWithAlphaComponent:0.12],NSForegroundColorAttributeName:ink};
 NSUInteger start=all ? 0 : self.typedText.length;
 editor.selectedRange=NSMakeRange(start,self.field.stringValue.length-start);
}
- (void)setSearchSite:(NSDictionary<NSString*,NSString*>*)site {
 _searchSite=[site copy]; _siteChip.hidden=site==nil;
 _siteChip.title=site[@"name"] ?: @"";
 [_siteChip setAccessibilityLabel:[@"Searching " stringByAppendingString:site[@"name"] ?: @""]];
 if(!site) _scopeFrom=nil;
 _ending=nil; [self applyTheme]; self.needsLayout=YES;
}
- (void)activateSite:(NSDictionary<NSString*,NSString*>*)site {
 [self activateSite:site restoreText:nil];
}
- (void)activateSite:(NSDictionary<NSString*,NSString*>*)site restoreText:(NSString*)restoreText {
 self.searchSite=site;
 _scopeFrom=[restoreText copy];
 self.suggestedSite=nil;
 [self setText:@"" selectAll:NO];
 [self.delegate hideSuggestions];
 [self focusSelectingAll:NO];
}
- (void)removeSite:(id)sender {
 NSString* restore=_scopeFrom;
 self.searchSite=nil;
 _scopeFrom=nil;
 if(restore.length && !self.field.stringValue.length) {
  [self setText:restore selectAll:NO];
  _preventInline=YES;
 }
 [self.delegate showSuggestionsForCard:self query:self.typedText];
 [self focusSelectingAll:NO];
}
- (void)setIsDarkTheme:(BOOL)dark { _isDarkTheme=dark; _customDarkSet=YES; [self applyTheme]; }
- (void)setOverPhotoBackground:(BOOL)overPhoto photoDark:(BOOL)photoDark { _overPhoto=overPhoto; _photoDark=photoDark; [self applyTheme]; }
- (void)setPlaceholder:(NSString*)placeholder { _placeholder=[placeholder copy]; [self applyTheme]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self applyTheme]; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; [self updateBreath]; }
- (void)viewDidHide { [super viewDidHide]; [self updateBreath]; }
- (void)viewDidUnhide { [super viewDidUnhide]; [self updateBreath]; }
- (void)applyTheme {
 if(!_surface) return;
 NSAppearance* appearance=self.effectiveAppearance;
 if(_overPhoto) appearance=[NSAppearance appearanceNamed:_photoDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
 else if(_customDarkSet) appearance=[NSAppearance appearanceNamed:_isDarkTheme ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];

 BOOL isDark=Dark(appearance);
 BOOL hasTintedPlate=NO;
 NSColor* plateSrgb=nil;
 if(!_overPhoto && self.accentColor) {
  plateSrgb=[self.accentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  if(plateSrgb) {
   const double luma=0.2126*plateSrgb.redComponent + 0.7152*plateSrgb.greenComponent + 0.0722*plateSrgb.blueComponent;
   isDark=(luma < 0.54);
   CGFloat ph=0, ps=0, pb=0, pa=1;
   [plateSrgb getHue:&ph saturation:&ps brightness:&pb alpha:&pa];
   hasTintedPlate=(ps > 0.06);
  }
 }
 NSColor* ink=self.inkColor ?: (isDark ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.95] : [NSColor colorWithCalibratedWhite:0.09 alpha:0.92]);
 NSColor* voiceCoral=[NSColor colorWithSRGBRed:1.0 green:0.27 blue:0.23 alpha:1.0];
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 if(_overPhoto) {
  _surface.backgroundColor=[NSColor colorWithCalibratedWhite:(isDark ? 0.08 : 0.98) alpha:(isDark ? 0.62 : 0.74)].CGColor;
  _surface.borderColor=(_refused ? [NSColor.systemRedColor colorWithAlphaComponent:0.55] : (_voiceListening ? [voiceCoral colorWithAlphaComponent:0.58] : [ink colorWithAlphaComponent:(isDark ? 0.28 : 0.22)])).CGColor;
  _surface.shadowOpacity=0.28f;
 } else if(hasTintedPlate && plateSrgb) {
  // Adaptive frosted card harmonized directly with the New Tab plate's color (regular, gradient, or Incognito).
  NSColor* lifted=isDark
   ? ([plateSrgb blendedColorWithFraction:0.15 ofColor:NSColor.whiteColor] ?: plateSrgb)
   : ([plateSrgb blendedColorWithFraction:0.70 ofColor:NSColor.whiteColor] ?: NSColor.whiteColor);
  _surface.backgroundColor=[lifted colorWithAlphaComponent:(isDark ? 0.80 : 0.86)].CGColor;
  _surface.borderColor=(_refused ? [NSColor.systemRedColor colorWithAlphaComponent:0.45] : (_voiceListening ? [voiceCoral colorWithAlphaComponent:0.52] : [ink colorWithAlphaComponent:(isDark ? 0.20 : 0.14)])).CGColor;
  _surface.shadowOpacity=isDark ? 0.22f : 0.06f;
 } else {
  _surface.backgroundColor=[ink colorWithAlphaComponent:isDark ? 0.068 : 0.042].CGColor;
  _surface.borderColor=(_refused ? [NSColor.systemRedColor colorWithAlphaComponent:0.40] : (_voiceListening ? [voiceCoral colorWithAlphaComponent:0.48] : [ink colorWithAlphaComponent:isDark ? 0.16 : 0.12])).CGColor;
  _surface.shadowOpacity=isDark ? 0.18f : 0.0f;
 }
 _breath.shadowColor=_voiceListening ? voiceCoral.CGColor : ink.CGColor;
 _siteChip.layer.backgroundColor=(hasTintedPlate && plateSrgb)
  ? [ink colorWithAlphaComponent:isDark ? 0.14 : 0.09].CGColor
  : [NSColor colorWithWhite:isDark?0.175:0.937 alpha:1].CGColor;
 _siteChip.contentTintColor=ink;
 if(_voiceBtn) {
  NSString* symName=_voiceListening ? @"mic.fill" : @"mic";
  NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:(_voiceListening ? 14.5 : 15.0) weight:(_voiceListening ? NSFontWeightSemibold : NSFontWeightMedium)];
  NSImage* img=[[NSImage imageWithSystemSymbolName:symName accessibilityDescription:@"Voice search"] imageWithSymbolConfiguration:cfg];
  [img setTemplate:YES];
  _voiceBtn.image=img;
  if(_voiceListening) {
   _voiceBtn.contentTintColor=voiceCoral;
   _voiceBtn.layer.backgroundColor=[voiceCoral colorWithAlphaComponent:_voiceBtn.hovered ? 0.22 : 0.14].CGColor;
   _voicePulseRing.backgroundColor=[voiceCoral colorWithAlphaComponent:0.24].CGColor;
  } else {
   CGFloat idleAlpha=_overPhoto ? (_voiceBtn.hovered ? 0.95 : 0.74) : (_voiceBtn.hovered ? 0.88 : (hasTintedPlate ? 0.62 : 0.46));
   _voiceBtn.contentTintColor=[ink colorWithAlphaComponent:idleAlpha];
   _voiceBtn.layer.backgroundColor=(_voiceBtn.hovered ? [ink colorWithAlphaComponent:(_overPhoto ? 0.14 : 0.09)] : NSColor.clearColor).CGColor;
  }
 }
 [CATransaction commit];
 self.field.textColor=ink;
 NSString* placeholder=_voiceListening ? (_voiceStatusHint ?: @"Listening…") : (_searchSite ? [@"Search " stringByAppendingString:_searchSite[@"name"]] : (_placeholder ?: @"Search or enter address"));
 const CGFloat phAlpha=_voiceListening ? 0.68 : (_overPhoto ? 0.68 : (hasTintedPlate ? 0.48 : 0.34));
 self.field.placeholderAttributedString=[[NSAttributedString alloc] initWithString:placeholder attributes:@{NSFontAttributeName:self.field.font,NSForegroundColorAttributeName:[ink colorWithAlphaComponent:phAlpha]}];
 [self updateBreath];
}
- (void)updateBreath {
 BOOL plays=self.window && !self.hiddenOrHasHiddenAncestor && !SlateOmniboxReducedMotion() && !LightMotion();
 if(!plays) { [_breath removeAnimationForKey:@"breath"]; return; }
 if([_breath animationForKey:@"breath"]) return;
 CABasicAnimation* scale=[CABasicAnimation animationWithKeyPath:@"transform.scale"]; scale.fromValue=@0.97; scale.toValue=@1.03;
 CABasicAnimation* fade=[CABasicAnimation animationWithKeyPath:@"opacity"]; fade.fromValue=@0.65; fade.toValue=@1;
 CAAnimationGroup* group=[CAAnimationGroup animation]; group.animations=@[scale,fade]; group.duration=2.6;
 group.autoreverses=YES; group.repeatCount=HUGE_VALF;
 group.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
 [_breath addAnimation:group forKey:@"breath"];
}
- (void)layout {
 [super layout]; CGFloat w=NSWidth(self.bounds),h=NSHeight(self.bounds);
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 _surface.frame=self.bounds; _breath.bounds=self.bounds; _breath.position=CGPointMake(w/2,h/2);
 CGPathRef path=CGPathCreateWithRoundedRect(self.bounds,14,14,NULL);
 _surface.shadowPath=path; _breath.shadowPath=path; CGPathRelease(path);
 [CATransaction commit];
 CGFloat rightPad=_showsVoiceButton ? 48.0 : 22.0;
 CGFloat chip=_searchSite ? MIN(MAX(0,w-22-rightPad-48),[_siteChip.title sizeWithAttributes:@{NSFontAttributeName:_siteChip.font}].width+34) : 0;
 _siteChip.frame=NSMakeRect(22,(h-22)/2,chip,22);
 CGFloat left=22+(chip>0 ? chip+8 : 0);
 self.field.frame=NSMakeRect(left,(h-22)/2,MAX(0,w-left-rightPad),22);
 _voiceBtn.hidden=!_showsVoiceButton;
 _voiceBtn.frame=NSMakeRect(MAX(0,w-42.0),round((h-30.0)*0.5),30.0,30.0);
 [CATransaction begin]; [CATransaction setDisableActions:YES];
 _voicePulseRing.bounds=CGRectMake(0,0,28.0,28.0);
 _voicePulseRing.position=CGPointMake(NSMidX(_voiceBtn.frame),NSMidY(_voiceBtn.frame));
 [CATransaction commit];
}
- (NSView*)hitTest:(NSPoint)point {
 NSPoint local=[self convertPoint:point fromView:self.superview];
 if(self.hidden || !NSPointInRect(local,self.bounds)) return nil;
 if(_showsVoiceButton && _voiceBtn && !_voiceBtn.hidden && NSPointInRect(local,_voiceBtn.frame)) return _voiceBtn;
 return !_siteChip.hidden && NSPointInRect(local,_siteChip.frame) ? _siteChip : self.field;
}
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)shake {
 _refused=YES; [self applyTheme];
 if(SlateOmniboxReducedMotion()) return;
 CAKeyframeAnimation* motion=[CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
 NSMutableArray* points=[NSMutableArray array];
 for(int i=0;i<=30;i++) { double t=i/30.0; [points addObject:@(sin(t*M_PI*6)*7*(1-t))]; }
 motion.values=points; motion.duration=0.5; motion.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
 [self.layer addAnimation:motion forKey:@"refusal"];
}
- (BOOL)handleDeleteSelectedSuggestion {
 if([self.delegate respondsToSelector:@selector(deleteSelectedSuggestion)]) {
  return [self.delegate deleteSelectedSuggestion];
 }
 return NO;
}
- (void)controlTextDidChange:(NSNotification*)note {
 if(_internalEdit) return;
 if(_voiceListening && [self.delegate respondsToSelector:@selector(cancelVoiceForOmniboxCard:)]) {
  [self.delegate cancelVoiceForOmniboxCard:self];
 }
 _refused=NO; [self applyTheme];
 NSString* oldTyped=_typed ?: @"";
 NSString* oldShown=_ending ?: @"";
 NSString* oldFull=[oldTyped stringByAppendingString:oldShown];
 NSString* next=self.field.stringValue ?: @"";

 // Detect paste (multi-character insertion or newlines) and sanitize javascript:/newlines
 BOOL looksLikePaste=NO;
 NSUInteger oldChars=CharacterCount(oldTyped);
 NSUInteger nextChars=CharacterCount(next);
 if([next rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location!=NSNotFound) {
  looksLikePaste=YES;
 } else if(nextChars>oldChars+1 && ![next isEqualToString:oldFull]) {
  // Distinguish real paste from programmatic setText followed by controlTextDidChange in tests
  if(![next isEqualToString:_prevField]) looksLikePaste=YES;
 }
 if(looksLikePaste && [self.delegate respondsToSelector:@selector(sanitizeOmniboxPaste:)]) {
  NSString* cleaned=[self.delegate sanitizeOmniboxPaste:next];
  if(cleaned && ![cleaned isEqualToString:next]) {
   next=cleaned;
   _internalEdit=YES;
   self.field.stringValue=next;
   _internalEdit=NO;
   NSTextView* ed=(NSTextView*)self.field.currentEditor;
   if([ed isKindOfClass:NSTextView.class]) ed.selectedRange=NSMakeRange(next.length,0);
  }
 }

 // Determine whether inline completion should be suppressed for this edit
 BOOL removed=_deleting || OnlyRemoved(oldFull,next);
 BOOL trailingSpace=next.length>0 && [NSCharacterSet.whitespaceCharacterSet characterIsMember:[next characterAtIndex:next.length-1]];
 NSTextView* editor=(NSTextView*)self.field.currentEditor;
 BOOL marked=[editor isKindOfClass:NSTextView.class] && editor.hasMarkedText;
 BOOL caretAtEnd=![editor isKindOfClass:NSTextView.class] || (editor.selectedRange.length==0 && editor.selectedRange.location==next.length);

 // Space-triggered site search: typing a single trailing space after an exact host/keyword
 if(!_searchSite && !removed && !marked && !looksLikePaste && oldTyped.length>0 &&
    ![oldTyped hasSuffix:@" "] && [next isEqualToString:[oldTyped stringByAppendingString:@" "]] &&
    [self.delegate respondsToSelector:@selector(exactSiteScopeForCard:query:)]) {
  NSDictionary<NSString*,NSString*>* scope=[self.delegate exactSiteScopeForCard:self query:oldTyped];
  if(scope) {
   _deleting=NO;
   [self activateSite:scope restoreText:next];
   return;
  }
 }

 _preventInline=removed || looksLikePaste || trailingSpace || !caretAtEnd || marked;
 _typed=[next copy];
 _prevField=[next copy];
 _ending=nil;

 [self.delegate showSuggestionsForCard:self query:_typed];

 if(!_preventInline && !_searchSite && [self.delegate respondsToSelector:@selector(completionForCard:query:)]) {
  NSString* suffix=[self.delegate completionForCard:self query:_typed];
  if(suffix.length) {
   _ending=[suffix copy];
   NSString* combined=[_typed stringByAppendingString:suffix];
   _prevField=[combined copy];
   _internalEdit=YES;
   self.field.stringValue=combined;
   _internalEdit=NO;
   if([editor isKindOfClass:NSTextView.class]) editor.selectedRange=NSMakeRange(_typed.length,suffix.length);
  }
 }
 _deleting=NO;
}
- (BOOL)control:(NSControl*)control textView:(NSTextView*)editor doCommandBySelector:(SEL)command {
 // Tab: enter site search chip if offered, otherwise accept inline completion
 if(command==@selector(insertTab:)) {
  if(self.suggestedSite && !self.searchSite) {
   NSString* from=self.field.stringValue.length ? self.field.stringValue : self.typedText;
   [self activateSite:self.suggestedSite restoreText:from];
   return YES;
  }
  if(_ending.length && NSMaxRange(editor.selectedRange)==editor.string.length) {
   NSString* accepted=self.field.stringValue;
   [self setText:accepted selectAll:NO];
   [self.delegate showSuggestionsForCard:self query:accepted];
   return YES;
  }
 }
 // Right arrow / Cmd+Right accepts inline completion and re-queries rows
 if((command==@selector(moveRight:) || command==@selector(moveToRightEndOfLine:) || command==@selector(moveToEndOfLine:)) &&
    _ending.length && NSMaxRange(editor.selectedRange)==editor.string.length) {
  NSString* accepted=self.field.stringValue;
  [self setText:accepted selectAll:NO];
  [self.delegate showSuggestionsForCard:self query:accepted];
  return YES;
 }
 // Backspace in empty scoped field leaves site search and restores prior text
 if(command==@selector(deleteBackward:) && self.searchSite && !self.field.stringValue.length) {
  [self removeSite:nil];
  return YES;
 }
 if(command==@selector(deleteWordBackward:)) {
  _deleting=YES;
  if(_ending.length && editor.selectedRange.length && NSMaxRange(editor.selectedRange)==editor.string.length) {
   [editor delete:nil]; _deleting=YES; [editor deleteWordBackward:nil]; return YES;
  }
  return NO;
 }
 if(command==@selector(deleteBackward:) || command==@selector(deleteForward:) || command==@selector(deleteWordForward:) ||
    command==@selector(deleteToBeginningOfLine:) || command==@selector(deleteToEndOfLine:)) {
  _deleting=YES; return NO;
 }
 if(command==@selector(insertNewline:)) {
  if(_voiceListening && [self.delegate respondsToSelector:@selector(cancelVoiceForOmniboxCard:)]) {
   [self.delegate cancelVoiceForOmniboxCard:self];
  }
  [self.delegate submitOmniboxCard:self];
  return YES;
 }
 if(command==@selector(moveDown:)) { [self.delegate moveSuggestionDelta:1]; return YES; }
 if(command==@selector(moveUp:)) { [self.delegate moveSuggestionDelta:-1]; return YES; }
 if(command==@selector(pageUp:) || command==@selector(scrollPageUp:)) {
  if([self.delegate respondsToSelector:@selector(jumpSuggestionToEdge:)]) { [self.delegate jumpSuggestionToEdge:NO]; return YES; }
 }
 if(command==@selector(pageDown:) || command==@selector(scrollPageDown:)) {
  if([self.delegate respondsToSelector:@selector(jumpSuggestionToEdge:)]) { [self.delegate jumpSuggestionToEdge:YES]; return YES; }
 }
 if(command==@selector(cancelOperation:)) {
  if(_voiceListening && [self.delegate respondsToSelector:@selector(cancelVoiceForOmniboxCard:)]) {
   [self.delegate cancelVoiceForOmniboxCard:self];
   return YES;
  }
  if(self.searchSite) { [self removeSite:nil]; return YES; }
  [self.delegate hideSuggestions];
  if([self.superview isKindOfClass:SlateOmniboxOverlay.class]) [(SlateOmniboxOverlay*)self.superview dismiss];
  return YES;
 }
 return NO;
}
- (NSMenu*)textView:(NSTextView*)view menu:(NSMenu*)menu forEvent:(NSEvent*)event atIndex:(NSUInteger)charIndex {
 NSString* clip=[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
 if(clip.length && [self.delegate respondsToSelector:@selector(classifyOmniboxPaste:)] &&
    [self.delegate respondsToSelector:@selector(performOmniboxPasteAction:card:)]) {
  NSDictionary<NSString*,NSString*>* action=[self.delegate classifyOmniboxPaste:clip];
  if(action[@"kind"]) {
   NSString* title=[action[@"kind"] isEqual:@"go"] ? @"Paste and Go" : @"Paste and Search";
   NSMenuItem* item=[[NSMenuItem alloc] initWithTitle:title action:@selector(triggerPasteAction:) keyEquivalent:@""];
   item.target=self;
   item.representedObject=action;
   NSInteger pasteIdx=-1;
   for(NSInteger i=0;i<menu.numberOfItems;++i) {
    if([menu itemAtIndex:i].action==@selector(paste:)) { pasteIdx=i; break; }
   }
   [menu insertItem:item atIndex:(pasteIdx>=0 ? pasteIdx+1 : 0)];
  }
 }
 return menu;
}
- (void)triggerPasteAction:(NSMenuItem*)item {
 NSDictionary<NSString*,NSString*>* action=item.representedObject;
 if(action && [self.delegate respondsToSelector:@selector(performOmniboxPasteAction:card:)]) {
  [self.delegate performOmniboxPasteAction:action card:self];
 }
}
@end

@implementation SlateOmniboxStack {
 BOOL _pointerInside;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)pointerInside { return _pointerInside; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 _pointerInside=YES;
 if(self.onPointerChange) self.onPointerChange(YES);
}
- (void)mouseExited:(NSEvent*)event {
 _pointerInside=NO;
 if(self.onPointerChange) self.onPointerChange(NO);
}
@end

@interface SlateOmniboxRow () {
 NSTextField* _title;
 NSTextField* _detail;
 NSImageView* _icon;
 NSTextField* _badge;
 NSButton* _removeBtn;
 NSView* _dot;
 NSString* _kind;
 dispatch_block_t _action;
 BOOL _hovering;
}
@end
@implementation SlateOmniboxRow
- (instancetype)initWithTitle:(NSString*)title detail:(NSString*)detail kind:(NSString*)kind image:(NSImage*)image action:(dispatch_block_t)action {
 self=[super initWithFrame:NSMakeRect(0,0,560,34)]; if(!self) return nil;
 _action=[action copy]; _kind=[kind copy] ?: @"visited";
 self.wantsLayer=YES; self.layer.cornerRadius=9; self.layer.cornerCurve=kCACornerCurveContinuous;
 self.translatesAutoresizingMaskIntoConstraints=NO; [self.heightAnchor constraintEqualToConstant:34].active=YES;
 _title=[NSTextField labelWithString:title ?: @""];
 _title.font=[_kind isEqual:@"calc"] ? [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:13];
 _detail=[NSTextField labelWithString:detail ?: @""]; _detail.font=[NSFont systemFontOfSize:12];
 for(NSTextField* label in @[_title,_detail]) { label.lineBreakMode=NSLineBreakByTruncatingTail; [self addSubview:label]; }
 if([_kind isEqual:@"open"]) {
  _dot=[[NSView alloc] initWithFrame:NSZeroRect]; _dot.wantsLayer=YES; _dot.layer.cornerRadius=2.5; [self addSubview:_dot];
  [self ensureBadgeWithText:@"Switch to Tab"];
 } else {
  NSString* symbol=nil;
  if([_kind isEqual:@"bookmark"]) symbol=@"bookmark";
  else if([_kind isEqual:@"command"]) symbol=@"command";
  else if([_kind isEqual:@"calc"]) symbol=@"equal.square";
  else if([_kind isEqual:@"create"]) symbol=@"plus.square";
  else if([_kind isEqual:@"bang"]) symbol=@"bolt.fill";
  else if([_kind isEqual:@"url"]) symbol=@"globe";
  else if([_kind isEqual:@"visited"]) symbol=@"clock";
  else if([_kind isEqual:@"search"] || [_kind isEqual:@"suggested"] || [_kind isEqual:@"site"]) symbol=@"magnifyingglass";
  if(image || symbol) {
   _icon=[[NSImageView alloc] initWithFrame:NSZeroRect];
   _icon.image=image ?: [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightMedium]];
   _icon.imageScaling=NSImageScaleProportionallyDown; [self addSubview:_icon];
  }
 }
 if([_kind isEqual:@"site"]) [self ensureBadgeWithText:@"Tab"];
 else if([_kind isEqual:@"calc"]) [self ensureBadgeWithText:@"Copy"];
 else if([_kind isEqual:@"create"]) [self ensureBadgeWithText:@"New"];
 self.accessibilityElement=YES; self.accessibilityRole=NSAccessibilityButtonRole;
 self.accessibilityLabel=[NSString stringWithFormat:@"%@%@%@",title,detail.length ? @", " : @"",detail ?: @""];
 [self applyColors]; return self;
}
- (void)ensureBadgeWithText:(NSString*)text {
 if(!text.length) { [_badge removeFromSuperview]; _badge=nil; self.needsLayout=YES; return; }
 if(!_badge) {
  _badge=[NSTextField labelWithString:text];
  _badge.font=[NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
  _badge.alignment=NSTextAlignmentCenter;
  _badge.wantsLayer=YES; _badge.layer.cornerRadius=5; _badge.layer.borderWidth=1;
  [self addSubview:_badge];
 } else {
  _badge.stringValue=text;
 }
 [self applyColors];
 self.needsLayout=YES;
}
- (void)setBadgeText:(NSString*)badgeText {
 _badgeText=[badgeText copy];
 [self ensureBadgeWithText:badgeText];
}
- (void)setRemoveAction:(dispatch_block_t)removeAction {
 _removeAction=[removeAction copy];
 if(_removeAction && !_removeBtn) {
  _removeBtn=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Remove from history"] target:self action:@selector(removeClicked:)];
  _removeBtn.bordered=NO;
  _removeBtn.imageScaling=NSImageScaleProportionallyDown;
  _removeBtn.toolTip=@"Remove suggestion (⇧⌦)";
  _removeBtn.hidden=YES;
  [self addSubview:_removeBtn];
  [self applyColors];
  self.needsLayout=YES;
 } else if(!_removeAction && _removeBtn) {
  [_removeBtn removeFromSuperview]; _removeBtn=nil;
 }
}
- (void)removeClicked:(id)sender { if(_removeAction) _removeAction(); }
- (BOOL)hovering { return _hovering; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self applyColors]; }
- (void)applyColors {
 BOOL dark=Dark(self.effectiveAppearance); NSColor* ink=SlateOmniboxInk(self.effectiveAppearance);
 _title.textColor=ink; _detail.textColor=[NSColor colorWithWhite:dark?0.58:0.55 alpha:1];
 _icon.contentTintColor=[_kind isEqual:@"calc"] || [_kind isEqual:@"create"] || [_kind isEqual:@"bang"] ? [ink colorWithAlphaComponent:0.78] : _detail.textColor;
 _dot.layer.backgroundColor=[ink colorWithAlphaComponent:0.65].CGColor;
 _badge.textColor=_detail.textColor;
 _badge.layer.borderColor=SlateOmniboxHairline(self.effectiveAppearance).CGColor;
 _badge.layer.backgroundColor=([_kind isEqual:@"open"] || [_kind isEqual:@"calc"]) ? [NSColor colorWithWhite:dark?0.16:0.95 alpha:1].CGColor : NSColor.clearColor.CGColor;
 _removeBtn.contentTintColor=_detail.textColor;
 _removeBtn.hidden=!(_removeAction && (_hovering || _highlighted));
 self.layer.backgroundColor=(_highlighted ? [NSColor colorWithWhite:dark?0.175:0.937 alpha:1] : _hovering ? [NSColor colorWithWhite:dark?0.15:0.965 alpha:1] : NSColor.clearColor).CGColor;
}
- (void)setHighlighted:(BOOL)highlighted { _highlighted=highlighted; [self applyColors]; }
- (void)layout {
 [super layout]; CGFloat w=NSWidth(self.bounds),lead=12,right=w-12;
 if(_removeBtn) {
  _removeBtn.frame=NSMakeRect(right-20,7,20,20);
  right-=26;
 }
 if(_badge) {
  CGFloat bw=MAX(30, ceil([_badge.stringValue sizeWithAttributes:@{NSFontAttributeName:_badge.font}].width)+14);
  _badge.frame=NSMakeRect(right-bw,8,bw,18);
  right-=(bw+10);
 }
 if(_icon || _dot) { _icon.frame=NSMakeRect(lead,10,14,14); _dot.frame=NSMakeRect(lead+4.5,14.5,5,5); lead+=24; }
 CGFloat available=MAX(0,right-lead);
 CGFloat titleWidth=MIN([_title.stringValue sizeWithAttributes:@{NSFontAttributeName:_title.font}].width+10,_detail.stringValue.length ? available*0.65 : available);
 _title.frame=NSMakeRect(lead,9,titleWidth,17);
 _detail.frame=NSMakeRect(lead+titleWidth+10,9,MAX(0,available-titleWidth-10),17);
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas]; for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event { _hovering=YES; [self applyColors]; }
- (void)mouseExited:(NSEvent*)event { _hovering=NO; [self applyColors]; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }
- (void)mouseDown:(NSEvent*)event {
 if(_removeBtn && !_removeBtn.hidden) {
  NSPoint pt=[self convertPoint:event.locationInWindow fromView:nil];
  if(NSPointInRect(pt,_removeBtn.frame)) { [self removeClicked:_removeBtn]; return; }
 }
 if(_action) _action();
}
- (BOOL)accessibilityPerformPress { if(_action) _action(); return YES; }
@end

@implementation SlateOmniboxOverlay {
 NSUInteger _presentation;
}
- (instancetype)initWithDelegate:(id<SlateOmniboxDelegate>)delegate {
 self=[super initWithFrame:NSZeroRect]; if(!self) return nil;
 _delegate=delegate; self.wantsLayer=YES; self.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 _backdrop=[[NSView alloc] initWithFrame:NSZeroRect]; _backdrop.wantsLayer=YES;
 [_backdrop addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(backdropClicked:)]];
 [self addSubview:_backdrop]; _card=[[SlateOmniboxCard alloc] initWithDelegate:delegate]; [self addSubview:_card];
 [self applyTheme]; return self;
}
- (NSTextField*)field { return _card.field; }
- (NSView*)fieldCard { return _card; }
- (BOOL)isShowing { return self.superview!=nil && !self.hidden; }
- (void)applyTheme { _backdrop.layer.backgroundColor=[SlateOmniboxGround(self.effectiveAppearance) colorWithAlphaComponent:0.74].CGColor; [_card applyTheme]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self applyTheme]; }
- (void)layout {
 [super layout]; _backdrop.frame=self.bounds;
 CGFloat width=MIN(kFieldWidth,MAX(0,NSWidth(self.bounds)-28));
 _card.frame=NSMakeRect(round((NSWidth(self.bounds)-width)/2),round((NSHeight(self.bounds)-kFieldHeight)/2)+30,width,kFieldHeight);
}
- (void)showOver:(NSView*)container initialText:(NSString*)text {
 ++_presentation; self.card.searchSite=nil; self.card.suggestedSite=nil;
 if(self.superview!=container) { self.frame=container.bounds; [container addSubview:self positioned:NSWindowAbove relativeTo:nil]; }
 self.hidden=NO; self.alphaValue=1;
 [_card setText:[text isEqual:@"about:blank"] ? @"" : (text ?: @"") selectAll:YES];
 [self applyTheme]; [self layoutSubtreeIfNeeded];
 [_card focusSelectingAll:YES];
 if(!SlateOmniboxReducedMotion()) {
  CABasicAnimation* fade=[CABasicAnimation animationWithKeyPath:@"opacity"]; fade.fromValue=@0; fade.toValue=@1; fade.duration=0.14;
  [_backdrop.layer addAnimation:fade forKey:@"arrival"];
  if(LightMotion()) { CABasicAnimation* scale=[CABasicAnimation animationWithKeyPath:@"transform.scale"]; scale.fromValue=@0.97; scale.toValue=@1; scale.duration=0.16; [_card.layer addAnimation:scale forKey:@"arrival"]; }
  else { CASpringAnimation* scale=[CASpringAnimation animationWithKeyPath:@"transform.scale"]; scale.fromValue=@0.97; scale.toValue=@1; scale.mass=1; scale.stiffness=341; scale.damping=30.3; scale.duration=scale.settlingDuration; [_card.layer addAnimation:scale forKey:@"arrival"]; }
 }
 [self.delegate showSuggestionsForCard:self.card query:self.card.typedText];
}
- (void)dismiss {
 NSUInteger mine=++_presentation; [self.delegate hideSuggestions];
 void (^finish)(void)=^{
  if(self->_presentation!=mine) return;
  self.hidden=YES; [self removeFromSuperview];
  if([self.delegate respondsToSelector:@selector(omniboxOverlayDidDismiss:)]) [self.delegate omniboxOverlayDidDismiss:self];
 };
 if(SlateOmniboxReducedMotion()) { finish(); return; }
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) { context.duration=0.14; self.animator.alphaValue=0; } completionHandler:finish];
}
- (void)backdropClicked:(id)sender { [self dismiss]; }
- (void)shake { [_card shake]; }
@end
