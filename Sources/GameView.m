#import "GameView.h"
#import <AudioToolbox/AudioToolbox.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, GameState) {
    GameStateMenu = 0,
    GameStatePlaying,
    GameStateGoal,
    GameStateOver
};

static const NSInteger kWinScore = 7;
static const CGFloat kMaxPaddleSpeed = 4000.0;

static UIColor *RedColor(void)  { return [UIColor colorWithRed:1.00 green:0.30 blue:0.35 alpha:1]; }
static UIColor *BlueColor(void) { return [UIColor colorWithRed:0.25 green:0.65 blue:1.00 alpha:1]; }
static CGFloat Clamp(CGFloat v, CGFloat lo, CGFloat hi) { return v < lo ? lo : (v > hi ? hi : v); }

#pragma mark - โต๊ะ (วาดครั้งเดียว)

@interface TableView : UIView
@property (nonatomic) CGFloat goalWidth;
@property (nonatomic) CGFloat border;
@end

@implementation TableView
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, b = self.border;

    [[UIColor colorWithRed:0.05 green:0.08 blue:0.16 alpha:1] setFill];
    UIRectFill(self.bounds);
    [[UIColor colorWithRed:0.10 green:0.16 blue:0.30 alpha:1] setFill];
    UIRectFill(CGRectInset(self.bounds, b, b));

    CGContextSetLineWidth(ctx, 4);
    [[UIColor colorWithWhite:1 alpha:0.35] setStroke];
    CGContextMoveToPoint(ctx, b, h / 2);
    CGContextAddLineToPoint(ctx, w - b, h / 2);
    CGContextStrokePath(ctx);
    CGFloat cr = w * 0.15;
    CGContextStrokeEllipseInRect(ctx, CGRectMake(w / 2 - cr, h / 2 - cr, cr * 2, cr * 2));

    CGFloat gr = self.goalWidth * 0.6;
    [[RedColor() colorWithAlphaComponent:0.5] setStroke];
    CGContextAddArc(ctx, w / 2, b, gr, 0, M_PI, 0);
    CGContextStrokePath(ctx);
    [[BlueColor() colorWithAlphaComponent:0.5] setStroke];
    CGContextAddArc(ctx, w / 2, h - b, gr, M_PI, 2 * M_PI, 0);
    CGContextStrokePath(ctx);

    [RedColor() setFill];
    UIRectFill(CGRectMake(w / 2 - self.goalWidth / 2, 0, self.goalWidth, b));
    [BlueColor() setFill];
    UIRectFill(CGRectMake(w / 2 - self.goalWidth / 2, h - b, self.goalWidth, b));
}
@end

#pragma mark - เกม

@implementation GameView {
    TableView *_table;
    UIView *_puck, *_paddleTop, *_paddleBottom;
    UILabel *_scoreTopLabel, *_scoreBottomLabel, *_msgTop, *_msgBottom;
    UIButton *_menuButton;
    UIView *_menuView;

    CADisplayLink *_link;
    CFTimeInterval _lastTimestamp, _lastHitSound;
    CGFloat _stateTimer;

    CGSize _size;
    CGFloat _border, _puckR, _paddleR, _goalW;

    CGPoint _puckPos, _puckVel;
    CGPoint _topPos, _bottomPos, _topTarget, _bottomTarget;
    UITouch *_topTouch, *_bottomTouch;

    NSInteger _scoreTop, _scoreBottom;
    GameState _state;
    BOOL _vsAI;
    CGFloat _aiSpeed;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.multipleTouchEnabled = YES;
        self.backgroundColor = [UIColor blackColor];

        _table = [[TableView alloc] initWithFrame:CGRectZero];
        _table.userInteractionEnabled = NO;
        _table.contentMode = UIViewContentModeRedraw;
        [self addSubview:_table];

        _scoreTopLabel = [self makeLabelWithSize:72 color:RedColor()];
        _scoreTopLabel.transform = CGAffineTransformMakeRotation(M_PI);
        _scoreBottomLabel = [self makeLabelWithSize:72 color:BlueColor()];

        _paddleTop = [self makePaddleWithColor:RedColor()];
        _paddleBottom = [self makePaddleWithColor:BlueColor()];

        _puck = [[UIView alloc] initWithFrame:CGRectZero];
        _puck.backgroundColor = [UIColor colorWithRed:1 green:0.85 blue:0.2 alpha:1];
        _puck.layer.borderColor = [UIColor whiteColor].CGColor;
        _puck.layer.borderWidth = 3;
        _puck.userInteractionEnabled = NO;
        [self addSubview:_puck];

        _msgTop = [self makeLabelWithSize:56 color:[UIColor whiteColor]];
        _msgTop.transform = CGAffineTransformMakeRotation(M_PI);
        _msgBottom = [self makeLabelWithSize:56 color:[UIColor whiteColor]];
        _msgTop.hidden = YES;
        _msgBottom.hidden = YES;

        _menuButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_menuButton setTitle:@"☰" forState:UIControlStateNormal];
        _menuButton.titleLabel.font = [UIFont boldSystemFontOfSize:30];
        _menuButton.backgroundColor = [UIColor colorWithWhite:1 alpha:0.15];
        _menuButton.layer.cornerRadius = 12;
        [_menuButton addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
        _menuButton.hidden = YES;
        [self addSubview:_menuButton];

        [self buildMenu];
        _state = GameStateMenu;
        [self updateScores];

        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        _link.preferredFramesPerSecond = 60;
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

#pragma mark สร้าง UI

- (UILabel *)makeLabelWithSize:(CGFloat)size color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = [UIFont boldSystemFontOfSize:size];
    l.textColor = color;
    l.textAlignment = NSTextAlignmentCenter;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.4;
    l.userInteractionEnabled = NO;
    [self addSubview:l];
    return l;
}

- (UIView *)makePaddleWithColor:(UIColor *)color {
    UIView *v = [[UIView alloc] initWithFrame:CGRectZero];
    v.backgroundColor = color;
    v.userInteractionEnabled = NO;
    v.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.8].CGColor;
    v.layer.borderWidth = 4;
    UIView *knob = [[UIView alloc] initWithFrame:CGRectZero];
    knob.tag = 1;
    knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
    knob.userInteractionEnabled = NO;
    [v addSubview:knob];
    [self addSubview:v];
    return v;
}

- (void)sizePaddle:(UIView *)v {
    CGFloat d = _paddleR * 2;
    v.bounds = CGRectMake(0, 0, d, d);
    v.layer.cornerRadius = _paddleR;
    UIView *knob = [v viewWithTag:1];
    CGFloat k = d * 0.45;
    knob.frame = CGRectMake((d - k) / 2, (d - k) / 2, k, k);
    knob.layer.cornerRadius = k / 2;
}

- (void)buildMenu {
    _menuView = [[UIView alloc] initWithFrame:CGRectZero];
    _menuView.backgroundColor = [UIColor colorWithRed:0.02 green:0.04 blue:0.10 alpha:0.88];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.tag = 10;
    title.text = @"🏒 Air Hockey";
    title.font = [UIFont boldSystemFontOfSize:72];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.adjustsFontSizeToFitWidth = YES;
    [_menuView addSubview:title];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectZero];
    hint.tag = 11;
    hint.text = @"ใครได้ 7 แต้มก่อน ชนะ!";
    hint.font = [UIFont systemFontOfSize:30];
    hint.textColor = [UIColor colorWithWhite:1 alpha:0.8];
    hint.textAlignment = NSTextAlignmentCenter;
    [_menuView addSubview:hint];

    NSArray<NSString *> *titles = @[@"👫  เล่น 2 คน", @"🤖  เล่นกับคอม (ง่าย)", @"🤖  เล่นกับคอม (ยาก)"];
    NSArray<UIColor *> *colors = @[[UIColor colorWithRed:0.2 green:0.75 blue:0.4 alpha:1], BlueColor(), RedColor()];
    for (NSInteger i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = 100 + i;
        [b setTitle:titles[i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:36];
        b.backgroundColor = colors[i];
        b.layer.cornerRadius = 24;
        [b addTarget:self action:@selector(menuChoice:) forControlEvents:UIControlEventTouchUpInside];
        [_menuView addSubview:b];
    }
    [self addSubview:_menuView];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    if (s.width < 1 || CGSizeEqualToSize(s, _size)) return;
    _size = s;
    CGFloat w = s.width, h = s.height, m = MIN(w, h);

    _border = 12;
    _puckR = m * 0.04;
    _paddleR = m * 0.075;
    _goalW = w * 0.38;

    _table.frame = self.bounds;
    _table.border = _border;
    _table.goalWidth = _goalW;
    [_table setNeedsDisplay];

    _puck.bounds = CGRectMake(0, 0, _puckR * 2, _puckR * 2);
    _puck.layer.cornerRadius = _puckR;
    [self sizePaddle:_paddleTop];
    [self sizePaddle:_paddleBottom];

    _scoreTopLabel.bounds = CGRectMake(0, 0, 120, 90);
    _scoreTopLabel.center = CGPointMake(w - 70, h / 2 - 65);
    _scoreBottomLabel.bounds = CGRectMake(0, 0, 120, 90);
    _scoreBottomLabel.center = CGPointMake(w - 70, h / 2 + 65);

    _msgTop.bounds = CGRectMake(0, 0, w - 60, 90);
    _msgTop.center = CGPointMake(w / 2, h * 0.25);
    _msgBottom.bounds = CGRectMake(0, 0, w - 60, 90);
    _msgBottom.center = CGPointMake(w / 2, h * 0.75);

    _menuButton.frame = CGRectMake(_border + 10, h / 2 - 30, 60, 60);

    _menuView.frame = self.bounds;
    [_menuView viewWithTag:10].frame = CGRectMake(20, h * 0.18, w - 40, 110);
    [_menuView viewWithTag:11].frame = CGRectMake(20, h * 0.18 + 110, w - 40, 50);
    for (NSInteger i = 0; i < 3; i++) {
        [_menuView viewWithTag:100 + i].frame = CGRectMake(w * 0.15, h * 0.42 + i * 130, w * 0.7, 100);
    }

    [self resetPaddles];
    [self resetPuckServeTop:NO];
    [self render];
}

#pragma mark เมนู / สถานะเกม

- (void)menuChoice:(UIButton *)b {
    NSInteger i = b.tag - 100;
    _vsAI = (i > 0);
    _aiSpeed = (i == 2) ? 950 : 480;
    _scoreTop = 0;
    _scoreBottom = 0;
    [self updateScores];
    _topTouch = nil;
    _bottomTouch = nil;
    [self resetPaddles];
    [self resetPuckServeTop:(arc4random_uniform(2) == 0)];
    [self showBottomMessage:nil top:nil];
    _menuView.hidden = YES;
    _menuButton.hidden = NO;
    _state = GameStatePlaying;
}

- (void)showMenu {
    _state = GameStateMenu;
    _topTouch = nil;
    _bottomTouch = nil;
    [self showBottomMessage:nil top:nil];
    _menuButton.hidden = YES;
    _menuView.hidden = NO;
    [self bringSubviewToFront:_menuView];
}

- (void)updateScores {
    _scoreTopLabel.text = [NSString stringWithFormat:@"%ld", (long)_scoreTop];
    _scoreBottomLabel.text = [NSString stringWithFormat:@"%ld", (long)_scoreBottom];
}

- (void)showBottomMessage:(NSString *)bottom top:(NSString *)top {
    _msgBottom.text = bottom;
    _msgBottom.hidden = (bottom == nil);
    _msgTop.text = top;
    _msgTop.hidden = (top == nil);
}

- (void)resetPaddles {
    CGFloat w = _size.width, h = _size.height;
    _topPos = _topTarget = CGPointMake(w / 2, h * 0.12);
    _bottomPos = _bottomTarget = CGPointMake(w / 2, h * 0.88);
}

- (void)resetPuckServeTop:(BOOL)top {
    CGFloat w = _size.width, h = _size.height;
    _puckPos = CGPointMake(w / 2, top ? h * 0.35 : h * 0.65);
    _puckVel = CGPointZero;
}

- (void)goalScoredByBottom:(BOOL)bottomScored {
    if (bottomScored) _scoreBottom++; else _scoreTop++;
    [self updateScores];
    AudioServicesPlaySystemSound(1025);

    if (_scoreBottom >= kWinScore || _scoreTop >= kWinScore) {
        BOOL bottomWins = (_scoreBottom >= kWinScore);
        NSString *win = @"🏆 ชนะแล้ว!";
        NSString *lose = @"เกือบแล้ว! ลองใหม่นะ";
        [self showBottomMessage:(bottomWins ? win : lose)
                            top:(_vsAI ? nil : (bottomWins ? lose : win))];
        _state = GameStateOver;
        _stateTimer = 3.0;
    } else {
        NSString *msg = @"🎉 เข้าประตู!";
        [self showBottomMessage:msg top:(_vsAI ? nil : msg)];
        _state = GameStateGoal;
        _stateTimer = 1.2;
        [self resetPuckServeTop:bottomScored]; // ฝั่งที่เสียประตูได้เสิร์ฟ
    }
}

#pragma mark Game loop

- (void)tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    CGFloat dt = (_lastTimestamp > 0) ? (CGFloat)(now - _lastTimestamp) : (CGFloat)(1.0 / 60.0);
    _lastTimestamp = now;
    if (dt <= 0) return;
    if (dt > 1.0 / 20.0) dt = 1.0 / 20.0;
    if (_size.width < 1) return;

    switch (_state) {
        case GameStatePlaying:
            [self stepPhysics:dt];
            break;
        case GameStateGoal:
            [self movePaddlesOnly:dt];
            _stateTimer -= dt;
            if (_stateTimer <= 0) {
                [self showBottomMessage:nil top:nil];
                _state = GameStatePlaying;
            }
            break;
        case GameStateOver:
            _stateTimer -= dt;
            if (_stateTimer <= 0) [self showMenu];
            break;
        default:
            break;
    }
    [self render];
}

- (void)render {
    _puck.center = _puckPos;
    _paddleTop.center = _topPos;
    _paddleBottom.center = _bottomPos;
}

- (CGPoint)clampPaddle:(CGPoint)p top:(BOOL)top {
    CGFloat w = _size.width, h = _size.height;
    p.x = Clamp(p.x, _border + _paddleR, w - _border - _paddleR);
    if (top) p.y = Clamp(p.y, _border + _paddleR, h / 2 - _paddleR);
    else     p.y = Clamp(p.y, h / 2 + _paddleR, h - _border - _paddleR);
    return p;
}

- (CGPoint)approachFrom:(CGPoint)from to:(CGPoint)to maxDist:(CGFloat)md {
    CGFloat dx = to.x - from.x, dy = to.y - from.y;
    CGFloat d = (CGFloat)sqrt(dx * dx + dy * dy);
    if (d <= md || d < 0.0001) return to;
    return CGPointMake(from.x + dx / d * md, from.y + dy / d * md);
}

- (void)movePaddlesOnly:(CGFloat)dt {
    if (_vsAI) [self updateAI:dt];
    _topPos = [self clampPaddle:[self approachFrom:_topPos to:_topTarget maxDist:kMaxPaddleSpeed * dt] top:YES];
    _bottomPos = [self clampPaddle:[self approachFrom:_bottomPos to:_bottomTarget maxDist:kMaxPaddleSpeed * dt] top:NO];
}

- (void)stepPhysics:(CGFloat)dt {
    if (_vsAI) [self updateAI:dt];

    CGPoint topOld = _topPos, botOld = _bottomPos;
    CGPoint topNew = [self clampPaddle:[self approachFrom:topOld to:_topTarget maxDist:kMaxPaddleSpeed * dt] top:YES];
    CGPoint botNew = [self clampPaddle:[self approachFrom:botOld to:_bottomTarget maxDist:kMaxPaddleSpeed * dt] top:NO];
    CGPoint topVel = CGPointMake((topNew.x - topOld.x) / dt, (topNew.y - topOld.y) / dt);
    CGPoint botVel = CGPointMake((botNew.x - botOld.x) / dt, (botNew.y - botOld.y) / dt);
    _topPos = topNew;
    _bottomPos = botNew;

    const int steps = 8; // แบ่งย่อยกันลูกทะลุไม้
    CGFloat sdt = dt / steps;
    for (int i = 1; i <= steps; i++) {
        CGFloat f = (CGFloat)i / steps;
        CGPoint tp = CGPointMake(topOld.x + (topNew.x - topOld.x) * f, topOld.y + (topNew.y - topOld.y) * f);
        CGPoint bp = CGPointMake(botOld.x + (botNew.x - botOld.x) * f, botOld.y + (botNew.y - botOld.y) * f);
        _puckPos.x += _puckVel.x * sdt;
        _puckPos.y += _puckVel.y * sdt;
        [self collidePaddleAt:tp velocity:topVel];
        [self collidePaddleAt:bp velocity:botVel];
        if ([self collideWalls]) return;
    }

    CGFloat friction = (CGFloat)pow(0.7, dt);
    _puckVel.x *= friction;
    _puckVel.y *= friction;
    CGFloat speed = (CGFloat)hypot(_puckVel.x, _puckVel.y);
    CGFloat maxSpeed = _size.height * 2.2;
    if (speed > maxSpeed) {
        _puckVel.x *= maxSpeed / speed;
        _puckVel.y *= maxSpeed / speed;
    }
}

- (void)collidePaddleAt:(CGPoint)pp velocity:(CGPoint)pv {
    CGFloat dx = _puckPos.x - pp.x, dy = _puckPos.y - pp.y;
    CGFloat d = (CGFloat)sqrt(dx * dx + dy * dy);
    CGFloat minD = _puckR + _paddleR;
    if (d >= minD) return;
    if (d < 0.001) {
        dx = 0;
        dy = (pp.y < _size.height / 2) ? 1 : -1;
        d = 1;
    }
    CGFloat nx = dx / d, ny = dy / d;
    _puckPos.x = pp.x + nx * minD;
    _puckPos.y = pp.y + ny * minD;
    CGFloat rvx = _puckVel.x - pv.x, rvy = _puckVel.y - pv.y;
    CGFloat vn = rvx * nx + rvy * ny;
    if (vn < 0) {
        _puckVel.x -= 1.9 * vn * nx;
        _puckVel.y -= 1.9 * vn * ny;
        if (vn < -60) [self playHit];
    }
}

- (BOOL)collideWalls {
    CGFloat w = _size.width, h = _size.height, r = _puckR, b = _border;
    BOOL hit = NO;

    if (_puckPos.x < b + r) {
        _puckPos.x = b + r; _puckVel.x = (CGFloat)fabs(_puckVel.x) * 0.9; hit = YES;
    } else if (_puckPos.x > w - b - r) {
        _puckPos.x = w - b - r; _puckVel.x = -(CGFloat)fabs(_puckVel.x) * 0.9; hit = YES;
    }

    BOOL inGoalX = fabs(_puckPos.x - w / 2) < (_goalW / 2 - r * 0.5);
    if (_puckPos.y < b + r) {
        if (inGoalX) {
            if (_puckPos.y < b) { [self goalScoredByBottom:YES]; return YES; }
        } else {
            _puckPos.y = b + r; _puckVel.y = (CGFloat)fabs(_puckVel.y) * 0.9; hit = YES;
        }
    } else if (_puckPos.y > h - b - r) {
        if (inGoalX) {
            if (_puckPos.y > h - b) { [self goalScoredByBottom:NO]; return YES; }
        } else {
            _puckPos.y = h - b - r; _puckVel.y = -(CGFloat)fabs(_puckVel.y) * 0.9; hit = YES;
        }
    }
    if (hit) [self playHit];
    return NO;
}

- (void)playHit {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastHitSound < 0.08) return;
    _lastHitSound = now;
    AudioServicesPlaySystemSound(1104);
}

#pragma mark AI (ฝั่งบน)

- (void)updateAI:(CGFloat)dt {
    CGFloat w = _size.width, h = _size.height;
    CGPoint target;
    if (_puckPos.y < h / 2) {
        if (_puckPos.y < _border + _paddleR * 1.2) {
            target = _puckPos; // ลูกติดขอบบน ดันออกด้านข้าง
        } else if (_topPos.y < _puckPos.y - _paddleR * 0.3) {
            target = CGPointMake(_puckPos.x, _puckPos.y + _puckR); // ตีลงไป
        } else {
            CGFloat side = (_topPos.x < _puckPos.x) ? -1 : 1; // อ้อมไปด้านหลังลูก
            target = CGPointMake(_puckPos.x + side * (_paddleR + _puckR + 10), _puckPos.y - _paddleR * 2);
        }
    } else {
        target = CGPointMake(w / 2 + (_puckPos.x - w / 2) * 0.45, h * 0.13); // กลับไปเฝ้าประตู
    }
    _topTarget = [self approachFrom:_topPos to:target maxDist:_aiSpeed * dt];
}

#pragma mark Touch (รองรับหลายนิ้ว)

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_state == GameStateMenu || _state == GameStateOver) return;
    CGFloat mid = _size.height / 2;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        if (p.y >= mid) {
            if (_bottomTouch == nil) { _bottomTouch = t; _bottomTarget = p; }
        } else if (!_vsAI) {
            if (_topTouch == nil) { _topTouch = t; _topTarget = p; }
        }
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        if (t == _bottomTouch) _bottomTarget = [t locationInView:self];
        else if (t == _topTouch) _topTarget = [t locationInView:self];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        if (t == _bottomTouch) _bottomTouch = nil;
        if (t == _topTouch) _topTouch = nil;
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}

@end