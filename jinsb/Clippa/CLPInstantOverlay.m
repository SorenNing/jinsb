#import "CLPInstantOverlay.h"

@interface CLPInstantOverlay ()
@property (nonatomic) UIView *pin;
@property (nonatomic) UIImageView *picture;
@property (nonatomic) UIButton *closeButton;
@property (nonatomic) UILabel *hint;
@property (nonatomic) BOOL selecting;
@property (nonatomic) BOOL trackingSelection;
@property (nonatomic) CGPoint start;
@property (nonatomic) CGRect selection;
@property (nonatomic) CGSize lastSize;
@end

@implementation CLPInstantOverlay

+ (void)installInWindow:(UIWindow *)window entry:(UINavigationItem *)entry {
    CLPInstantOverlay *overlay = [[self alloc] initWithFrame:window.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = UIColor.clearColor;
    overlay.opaque = NO;
    overlay.hidden = YES;
    [window addSubview:overlay];

    UIBarButtonItem *button = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"viewfinder"]
        style:UIBarButtonItemStylePlain target:overlay action:@selector(beginSelection)];
    button.accessibilityLabel = NSLocalizedString(@"Clippa · Pin a region", nil);
    button.accessibilityIdentifier = @"clippa.begin";
    entry.rightBarButtonItem = button;
    UITapGestureRecognizer *trigger = [[UITapGestureRecognizer alloc] initWithTarget:overlay action:@selector(beginSelection)];
    trigger.numberOfTouchesRequired = 2;
    trigger.numberOfTapsRequired = 2;
    [window.rootViewController.view addGestureRecognizer:trigger];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _lastSize = frame.size;
    _hint = [UILabel new];
    _hint.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.textColor = UIColor.whiteColor;
    _hint.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.85];
    _hint.layer.cornerRadius = 18;
    _hint.clipsToBounds = YES;
    [self addSubview:_hint];

    _pin = [UIView new];
    _pin.accessibilityIdentifier = @"clippa.pin";
    _pin.layer.shadowColor = UIColor.blackColor.CGColor;
    _pin.layer.shadowOffset = CGSizeMake(0, 3);
    _pin.layer.shadowRadius = 8;
    _pin.layer.shadowOpacity = 0.3;
    _picture = [UIImageView new];
    _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _picture.layer.cornerRadius = 8;
    _picture.layer.cornerCurve = kCACornerCurveContinuous;
    _picture.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.7].CGColor;
    _picture.layer.borderWidth = 1;
    _picture.clipsToBounds = YES;
    [_pin addSubview:_picture];
    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)];
    drag.maximumNumberOfTouches = 1;
    [_pin addGestureRecognizer:drag];
    [_pin addGestureRecognizer:[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(zoom:)]];
    UITapGestureRecognizer *dismiss = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
    dismiss.numberOfTapsRequired = 2;
    [_pin addGestureRecognizer:dismiss];
    [self addSubview:_pin];

    _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    UIImageSymbolConfiguration *symbol = [UIImageSymbolConfiguration configurationWithPointSize:23 weight:UIImageSymbolWeightSemibold];
    symbol = [symbol configurationByApplyingConfiguration:[UIImageSymbolConfiguration configurationWithPaletteColors:
        @[UIColor.whiteColor, [UIColor colorWithWhite:0.12 alpha:0.9]]]];
    [_closeButton setImage:[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:symbol] forState:UIControlStateNormal];
    _closeButton.accessibilityLabel = NSLocalizedString(@"Close", nil);
    _closeButton.accessibilityIdentifier = @"clippa.close";
    [_closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_closeButton];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resign:)
        name:UISceneWillDeactivateNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(activate:)
        name:UISceneDidActivateNotification object:nil];
    return self;
}

- (void)beginSelection {
    if (self.selecting || self.window.rootViewController.presentedViewController) return;
    [self.superview bringSubviewToFront:self];
    self.hidden = NO;
    self.pin.hidden = YES;
    self.hint.text = NSLocalizedString(@"Drag to select, release to pin", nil);
    self.hint.hidden = NO;
    self.selecting = YES;
    self.selection = CGRectZero;
    [self setNeedsLayout];
    [self setNeedsDisplay];
}

- (void)endSelection {
    self.trackingSelection = NO;
    self.selecting = NO;
    self.closeButton.hidden = NO;
    self.hint.hidden = YES;
    self.pin.hidden = NO;
    self.hidden = self.picture.image == nil;
    [self setNeedsLayout];
    [self setNeedsDisplay];
}

- (void)close {
    if (!self.selecting) self.picture.image = nil;
    [self endSelection];
}

- (void)resign:(NSNotification *)note {
    if (note.object != self.window.windowScene) return;
    [self endSelection];
    self.hidden = YES;
}

- (void)activate:(NSNotification *)note {
    if (note.object == self.window.windowScene && self.picture.image) self.hidden = NO;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self && !self.selecting ? nil : hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect safe = self.safeAreaLayoutGuide.layoutFrame;
    if (CGRectIsEmpty(safe)) return;
    if (!CGSizeEqualToSize(self.lastSize, self.bounds.size)) {
        if (self.lastSize.width && self.lastSize.height) {
            self.pin.center = CGPointMake(self.pin.center.x * self.bounds.size.width / self.lastSize.width,
                                          self.pin.center.y * self.bounds.size.height / self.lastSize.height);
        }
        self.lastSize = self.bounds.size;
        if (self.selecting) [self endSelection];
    }
    if (self.selecting) {
        CGFloat width = MIN(safe.size.width - 96, self.hint.intrinsicContentSize.width + 28);
        self.hint.frame = CGRectMake(CGRectGetMidX(safe) - width/2, safe.origin.y + 12, width, 36);
        self.closeButton.frame = CGRectMake(CGRectGetMaxX(safe) - 48, safe.origin.y + 8, 44, 44);
    } else if (self.picture.image) {
        CGRect rect = self.pin.frame;
        CGFloat fit = MIN(1, MIN(safe.size.width / rect.size.width, safe.size.height / rect.size.height));
        rect.size = CGSizeMake(rect.size.width * fit, rect.size.height * fit);
        rect.origin.x = MAX(safe.origin.x, MIN(rect.origin.x, CGRectGetMaxX(safe) - rect.size.width));
        rect.origin.y = MAX(safe.origin.y, MIN(rect.origin.y, CGRectGetMaxY(safe) - rect.size.height));
        self.pin.frame = rect;
        self.picture.frame = self.pin.bounds;
        self.closeButton.frame = CGRectMake(MIN(CGRectGetMaxX(rect) - 22, CGRectGetMaxX(safe) - 44),
                                              MAX(CGRectGetMinY(rect) - 22, safe.origin.y), 44, 44);
    }
}

- (void)drag:(UIPanGestureRecognizer *)gesture {
    CGPoint delta = [gesture translationInView:self];
    self.pin.center = CGPointMake(self.pin.center.x + delta.x, self.pin.center.y + delta.y);
    [gesture setTranslation:CGPointZero inView:self];
    [self setNeedsLayout];
}

- (void)zoom:(UIPinchGestureRecognizer *)gesture {
    CGSize size = self.pin.bounds.size;
    CGFloat factor = MAX(gesture.scale, 44 / MAX(size.width, size.height));
    self.pin.bounds = CGRectMake(0, 0, size.width * factor, size.height * factor);
    gesture.scale = 1;
    [self setNeedsLayout];
}

- (CGPoint)bounded:(UITouch *)touch {
    CGPoint p = [touch locationInView:self];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    p.x = p.x < 10 ? 0 : p.x > w - 10 ? w : p.x;
    p.y = p.y < 10 ? 0 : p.y > h - 10 ? h : p.y;
    return p;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.selecting) return;
    self.start = [self bounded:touches.anyObject];
    self.trackingSelection = YES;
    self.hint.hidden = YES;
    self.closeButton.hidden = YES;
    self.selection = CGRectZero;
    [self setNeedsDisplay];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.trackingSelection) return;
    CGPoint p = [self bounded:touches.anyObject];
    self.selection = CGRectStandardize(CGRectMake(self.start.x, self.start.y, p.x - self.start.x, p.y - self.start.y));
    [self setNeedsDisplay];
}

- (void)resetDrag {
    self.trackingSelection = NO;
    self.selection = CGRectZero;
    self.closeButton.hidden = NO;
    self.hint.hidden = NO;
    [self setNeedsDisplay];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.trackingSelection) [self resetDrag];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.trackingSelection) return;
    [self touchesMoved:touches withEvent:event];
    CGRect rect = self.selection;
    [self resetDrag];
    if (rect.size.width < 8 || rect.size.height < 8) return;
    UIView *page = self.window.rootViewController.view;
    CGRect area = [page convertRect:rect fromView:self];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = self.traitCollection.displayScale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:area format:format];
    __block BOOL captured = NO;
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        captured = [page drawViewHierarchyInRect:page.bounds afterScreenUpdates:NO];
    }];
    if (!captured) {
        self.hint.text = NSLocalizedString(@"Couldn't capture this region", nil);
        [self setNeedsLayout];
        return;
    }
    self.picture.image = image;
    self.pin.frame = rect;
    [self endSelection];
}

- (void)drawRect:(CGRect)rect {
    if (!self.selecting) return;
    UIBezierPath *shade = [UIBezierPath bezierPathWithRect:self.bounds];
    shade.usesEvenOddFillRule = YES;
    [shade appendPath:[UIBezierPath bezierPathWithRect:self.selection]];
    [[UIColor colorWithWhite:0 alpha:0.42] setFill];
    [shade fill];
    if (CGRectIsEmpty(self.selection)) return;
    UIBezierPath *grid = [UIBezierPath bezierPath];
    for (NSInteger i = 1; i <= 2; i++) {
        CGFloat x = self.selection.origin.x + self.selection.size.width * i / 3;
        CGFloat y = self.selection.origin.y + self.selection.size.height * i / 3;
        [grid moveToPoint:CGPointMake(x, CGRectGetMinY(self.selection))];
        [grid addLineToPoint:CGPointMake(x, CGRectGetMaxY(self.selection))];
        [grid moveToPoint:CGPointMake(CGRectGetMinX(self.selection), y)];
        [grid addLineToPoint:CGPointMake(CGRectGetMaxX(self.selection), y)];
    }
    [[UIColor colorWithWhite:1 alpha:0.35] setStroke];
    [grid stroke];
    UIBezierPath *border = [UIBezierPath bezierPathWithRect:CGRectInset(self.selection,-1,-1)];
    border.lineWidth = 2;
    [UIColor.whiteColor setStroke];
    [border stroke];
}
@end
