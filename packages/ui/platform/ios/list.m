// Lists: collection views whose cells show the rows the core binds when
// UIKit asks for them, and the queue of changes that make UIKit bind cells,
// applied only once the call into the core that sent them has returned.
#import "vxui_ios.h"

#include <string.h>

// The height a cell is laid out at before its row is bound.
#define ESTIMATED_HEIGHT 44.0

@interface VXUIListView () <UICollectionViewDataSource, UICollectionViewDelegate>
// Whether the list waits in [queued].
@property(nonatomic) BOOL queued;
// Whether UIKit is asking it for a cell, when its own changes wait.
@property(nonatomic) BOOL binding;
// Whether its view was destroyed or the backend released, so it no longer
// calls the core.
@property(nonatomic) BOOL dead;
- (void)flush;
@end

// The cell a bind in progress passes as new, which the create record of its
// id names, and the list it belongs to.
static VXUIListCell *pending_cell;
static VXUIListView *pending_list;
// The lists with changes waiting, in the order they were queued.
static NSMutableArray<VXUIListView *> *queued;
static bool flushing;
static bool flush_scheduled;
static NSHashTable<VXUIListView *> *live_lists;

static void schedule_flush(void);

// Returns the first label shown in [v]'s subtree, depth first.
static UIView *first_text(UIView *v) {
    for (UIView *c in v.subviews) {
        if (c.hidden) continue;
        if ([c isKindOfClass:[UILabel class]]) return c;
        UIView *t = first_text(c);
        if (t != nil) return t;
    }
    return nil;
}

// Returns whether [v]'s subtree holds a control or a text input.
static bool has_control(UIView *v) {
    for (UIView *c in v.subviews) {
        if (c.hidden) continue;
        if ([c isKindOfClass:[UIControl class]] || vxui_ios_is_input(c) || has_control(c)) return true;
    }
    return false;
}

// Adds the labels of the accessibility elements in [v]'s subtree to [out].
static void gather_labels(UIView *v, NSMutableArray<NSString *> *out) {
    for (UIView *c in v.subviews) {
        if (c.hidden || c.alpha < 0.01) continue;
        if (c.isAccessibilityElement) {
            NSString *l = c.accessibilityLabel;
            // A label's own text, when the accessibility runtime hasn't
            // derived its label yet.
            if (l.length == 0 && [c isKindOfClass:[UILabel class]]) l = ((UILabel *)c).attributedText.string;
            if (l.length > 0) [out addObject:l];
            continue;
        }
        gather_labels(c, out);
    }
}

@implementation VXUIListCell {
    NSLayoutConstraint *_separatorLeading;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.autoresizesSubviews = NO;
        _separatorLeading = [self.separatorLayoutGuide.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor];
        _separatorLeading.active = YES;
    }
    return self;
}

// Starts the separator at the row's first text, as the platform's own rows
// do.
- (void)alignSeparator {
    UIView *t = first_text(self.contentView);
    CGFloat x = 0;
    if (t != nil) {
        CGRect r = [t convertRect:t.bounds toView:self.contentView];
        bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        x = rtl ? self.contentView.bounds.size.width - CGRectGetMaxX(r) : r.origin.x;
    }
    if (_separatorLeading.constant != x) _separatorLeading.constant = x;
}

// Takes the height the core gave, with no measuring of its own.
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)a {
    if (self.rowHeight <= 0) return a;
    UICollectionViewLayoutAttributes *p = [a copy];
    CGRect f = p.frame;
    f.size.height = self.rowHeight;
    p.frame = f;
    return p;
}

// One element reading the row's texts, unless the row holds controls,
// which stay elements of their own.
- (BOOL)isAccessibilityElement {
    return !has_control(self.contentView);
}

- (NSString *)accessibilityLabel {
    NSString *set = [super accessibilityLabel];
    if (set.length > 0) return set;
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    gather_labels(self.contentView, labels);
    return labels.count > 0 ? [labels componentsJoinedByString:@", "] : nil;
}
@end

// Returns the layout of a list of [look] with [columns] cells on a line,
// over [background].
static UICollectionViewLayout *list_layout(uint32_t look, NSInteger columns, UIColor *background) {
    if (columns > 1) {
        NSCollectionLayoutDimension *h = [NSCollectionLayoutDimension estimatedDimension:ESTIMATED_HEIGHT];
        NSCollectionLayoutItem *item = [NSCollectionLayoutItem
            itemWithLayoutSize:[NSCollectionLayoutSize
                                   sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1.0 / columns]
                                          heightDimension:h]];
        NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup
            horizontalGroupWithLayoutSize:[NSCollectionLayoutSize
                                              sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
                                                     heightDimension:h]
                         repeatingSubitem:item
                                    count:columns];
        NSCollectionLayoutSection *section = [NSCollectionLayoutSection sectionWithGroup:group];
        return [[UICollectionViewCompositionalLayout alloc] initWithSection:section];
    }
    UICollectionLayoutListAppearance a = look == VXUI_CASE_listStyle_inset     ? UICollectionLayoutListAppearanceInsetGrouped
                                         : look == VXUI_CASE_listStyle_grouped ? UICollectionLayoutListAppearanceGrouped
                                                                               : UICollectionLayoutListAppearancePlain;
    UICollectionLayoutListConfiguration *c = [[UICollectionLayoutListConfiguration alloc] initWithAppearance:a];
    c.backgroundColor = background;
    return [UICollectionViewCompositionalLayout layoutWithListConfiguration:c];
}

@implementation VXUIListView {
    NSMutableArray<NSNumber *> *_counts;
    // The data changes and scrolls waiting, in order.
    NSMutableArray<void (^)(void)> *_ops;
    // The cells whose row height changed.
    NSMutableSet<VXUIListCell *> *_resized;
    // Every cell made for the list, on screen or in UIKit's pool.
    NSMutableSet<VXUIListCell *> *_cells;
    // The reuse identifier of each reuse group, registered.
    NSMutableDictionary<NSNumber *, NSString *> *_identifiers;
    BOOL _needsLayout;
    BOOL _needsReload;
    // The item an animated scroll goes to, or nil, how the scroll's flags
    // place it, and how often it may still aim again.
    NSIndexPath *_target;
    uint8_t _place;
    int _aims;
    // The offset last reported at rest, and whether a report waits.
    CGFloat _rested;
    BOOL _restQueued;
    // Whether a tap on the status bar scrolls it to the top.
    BOOL _toTop;
}

- (instancetype)init {
    self = [super initWithFrame:CGRectZero
           collectionViewLayout:list_layout(VXUI_CASE_listStyle_automatic, 1, [UIColor systemBackgroundColor])];
    if (self) {
        _columns = 1;
        _counts = [NSMutableArray array];
        _ops = [NSMutableArray array];
        _resized = [NSMutableSet set];
        _cells = [NSMutableSet set];
        _identifiers = [NSMutableDictionary dictionary];
        self.backgroundColor = [UIColor systemBackgroundColor];
        self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        self.alwaysBounceVertical = YES;
        self.prefetchingEnabled = YES;
        self.selfSizingInvalidation = UICollectionViewSelfSizingInvalidationEnabled;
        self.dataSource = self;
        self.delegate = self;
        if (live_lists == nil) live_lists = [NSHashTable weakObjectsHashTable];
        [live_lists addObject:self];
    }
    return self;
}

- (NSArray<NSNumber *> *)counts {
    return _counts;
}

// Queues the list for the next flush.
- (void)enqueue {
    if (self.dead) return;
    if (!self.queued) {
        self.queued = YES;
        if (queued == nil) queued = [NSMutableArray array];
        [queued addObject:self];
    }
    schedule_flush();
}

// Returns the background shown: the one set, or the look's.
- (UIColor *)shownBackground {
    if (_background != nil) return _background;
    bool plain = _columns > 1 || _look == VXUI_CASE_listStyle_automatic || _look == VXUI_CASE_listStyle_plain;
    return plain ? [UIColor systemBackgroundColor] : [UIColor systemGroupedBackgroundColor];
}

- (void)setLook:(uint32_t)look {
    if (look == _look) return;
    _look = look;
    _needsLayout = YES;
    self.backgroundColor = [self shownBackground];
    [self enqueue];
}

- (void)setColumns:(NSInteger)columns {
    if (columns < 1) columns = 1;
    if (columns == _columns) return;
    _columns = columns;
    _needsLayout = YES;
    self.backgroundColor = [self shownBackground];
    [self enqueue];
}

- (void)setBackground:(UIColor *)background {
    _background = background;
    self.backgroundColor = [self shownBackground];
    _needsLayout = YES;
    [self enqueue];
}

// Binds the cells again at a new width.
- (void)setBounds:(CGRect)bounds {
    CGFloat was = self.bounds.size.width;
    [super setBounds:bounds];
    if (bounds.size.width != was && _counts.count > 0) {
        _needsReload = YES;
        [self enqueue];
    }
}

- (void)queueOp:(void (^)(void))op {
    [_ops addObject:op];
    [self enqueue];
}

// Returns the content offset that places the item [ip] as [place], the
// flags of a scrollToItem command, says, kept within the content.
- (CGFloat)offsetOf:(NSIndexPath *)ip place:(uint8_t)place {
    UIEdgeInsets i = self.adjustedContentInset;
    CGFloat visible = self.bounds.size.height - i.top - i.bottom;
    CGFloat most = fmax(0, self.contentSize.height - visible);
    CGRect f = [self layoutAttributesForItemAtIndexPath:ip].frame;
    CGFloat y = f.origin.y;
    if (place & VXUI_SCROLL_CENTER) {
        y = CGRectGetMidY(f) - visible / 2;
    } else if (place & VXUI_SCROLL_BOTTOM) {
        NSUInteger s = (NSUInteger)ip.section;
        bool last = s + 1 == _counts.count && ip.item + 1 == _counts[s].integerValue;
        y = last ? most : CGRectGetMaxY(f) - visible;
    } else if (ip.section == 0 && ip.item == 0) {
        y = 0;
    }
    return fmin(fmax(y, 0), most) - i.top;
}

// Moves to the item [ip] at once. Rows bound on the way take their own
// heights in place of the estimate, which moves the item, so it aims again
// until the item stays.
- (void)jumpTo:(NSIndexPath *)ip place:(uint8_t)place {
    [self layoutIfNeeded];
    for (int turn = 0; turn < 10; turn++) {
        CGFloat y = [self offsetOf:ip place:place];
        if (fabs(y - self.contentOffset.y) < 0.5) break;
        [self setContentOffset:CGPointMake(self.contentOffset.x, y) animated:NO];
        [self layoutIfNeeded];
    }
}

- (void)scrollTo:(NSIndexPath *)ip flags:(uint8_t)flags {
    _target = nil;
    bool animated = (flags & VXUI_SCROLL_ANIMATED) != 0 && vxui_ios_scroll_animations();
    if (animated) [self layoutIfNeeded];
    CGFloat y = animated ? [self offsetOf:ip place:flags] : 0;
    if (!animated || fabs(y - self.contentOffset.y) < 0.5) {
        [self jumpTo:ip place:flags];
        [self rest];
        return;
    }
    _target = ip;
    _place = flags;
    _aims = 4;
    [self setContentOffset:CGPointMake(self.contentOffset.x, y) animated:YES];
}

- (void)rest {
    _rested = self.contentOffset.y;
    vxui_ios_scroll_ended(self);
}

// Returns whether a scroll is under way, whose end reports the offset.
- (bool)moving {
    return _target != nil || _toTop || self.isTracking || self.isDragging || self.isDecelerating;
}

// Reports an offset that changed with no scroll, as when rows went.
- (void)layoutSubviews {
    [super layoutSubviews];
    if (_restQueued || self.dead || [self moving] ||
        fabs(self.contentOffset.y - _rested) < 0.5 || !(vxui_ios_events_on((uint32_t)self.tag) & (1u << VXUI_EVENT_scrollEnd))) {
        return;
    }
    _restQueued = YES;
    __weak VXUIListView *weak = self;
    [self queueOp:^{
        [weak restIfMoved];
    }];
}

- (void)restIfMoved {
    _restQueued = NO;
    if (![self moving] && fabs(self.contentOffset.y - _rested) >= 0.5) [self rest];
}

- (void)scrollViewDidScroll:(UIScrollView *)s {
    vxui_ios_scrolled(s);
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)s {
    (void)s;
    _target = nil;
    _toTop = NO;
}

- (void)scrollViewWillEndDragging:(UIScrollView *)s
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)target {
    vxui_ios_snap_target(s, velocity, target);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)decelerate {
    (void)s;
    if (!decelerate) [self rest];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
    (void)s;
    if ([self settleSnap]) return;
    [self rest];
}

// Moves a list that snaps to rows onto the nearest one, when rows bound on
// the way took heights other than their estimates and moved it; returns
// whether an animated move began, which reports the rest at its end.
- (BOOL)settleSnap {
    if (self.snap < VXUI_CASE_scrollSnap_start) return NO;
    for (int turn = 0; turn < 4; turn++) {
        [self layoutIfNeeded];
        CGFloat top = self.adjustedContentInset.top;
        CGFloat at = self.contentOffset.y + top;
        CGFloat y = vxui_ios_snap_pick(vxui_ios_list_snap_offsets(self, at), at, at, 0) - top;
        if (fabs(y - self.contentOffset.y) < 0.5) return NO;
        if (vxui_ios_scroll_animations()) {
            [self setContentOffset:CGPointMake(self.contentOffset.x, y) animated:YES];
            return YES;
        }
        [self setContentOffset:CGPointMake(self.contentOffset.x, y) animated:NO];
    }
    return NO;
}

- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)s {
    (void)s;
    _target = nil;
    _toTop = YES;
    return YES;
}

- (void)scrollViewDidScrollToTop:(UIScrollView *)s {
    (void)s;
    _toTop = NO;
    [self rest];
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s {
    (void)s;
    NSIndexPath *ip = _target;
    if (ip != nil) {
        CGFloat y = [self offsetOf:ip place:_place];
        if (_aims-- > 0 && fabs(y - self.contentOffset.y) >= 1) {
            [self setContentOffset:CGPointMake(self.contentOffset.x, y) animated:YES];
            return;
        }
        _target = nil;
        [self jumpTo:ip place:_place];
    }
    [self rest];
}

- (void)queueResize:(VXUIListCell *)cell {
    [_resized addObject:cell];
    [self enqueue];
}

- (void)adopt:(VXUIListCell *)cell {
    [_cells addObject:cell];
}

- (NSArray<UIView *> *)drop {
    self.dead = YES;
    self.dataSource = nil;
    self.delegate = nil;
    [_ops removeAllObjects];
    [_resized removeAllObjects];
    NSArray<UIView *> *cells = _cells.allObjects;
    [_cells removeAllObjects];
    return cells;
}

// Applies the changes of the listUpdate payload [d].
- (void)applyChanges:(NSData *)d {
    // The numbers of items change, so a scroll under way ends where UIKit
    // takes it.
    _target = nil;
    const uint8_t *p = d.bytes;
    uint32_t n;
    memcpy(&n, p, 4);
    const vxui_list_change *changes = (const vxui_list_change *)(const void *)(p + 4);
    vxui_list_change first;
    if (n > 0) memcpy(&first, changes, sizeof first);
    bool reload = n > 0 && first.kind == VXUI_LIST_SECTIONS;
    NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
    if (reload) {
        for (int32_t s = 0; s < first.item; s++) [counts addObject:@0];
    } else {
        [counts addObjectsFromArray:_counts];
    }
    NSMutableArray<NSIndexPath *> *removed = [NSMutableArray array], *inserted = [NSMutableArray array];
    NSMutableArray<NSIndexPath *> *movedFrom = [NSMutableArray array], *movedTo = [NSMutableArray array];
    for (uint32_t i = reload ? 1 : 0; i < n; i++) {
        vxui_list_change c;
        memcpy(&c, changes + i, sizeof c);
        if (c.section < 0 || (NSUInteger)c.section >= counts.count) continue;
        NSInteger count = counts[(NSUInteger)c.section].integerValue;
        switch (c.kind) {
        case VXUI_LIST_COUNT:
            counts[(NSUInteger)c.section] = @(c.item);
            // A count outside a reload can't be animated.
            reload = true;
            break;
        case VXUI_LIST_REMOVE:
            [removed addObject:[NSIndexPath indexPathForItem:c.item inSection:c.section]];
            counts[(NSUInteger)c.section] = @(count - 1);
            break;
        case VXUI_LIST_INSERT:
            [inserted addObject:[NSIndexPath indexPathForItem:c.item inSection:c.section]];
            counts[(NSUInteger)c.section] = @(count + 1);
            break;
        case VXUI_LIST_MOVE:
            [movedFrom addObject:[NSIndexPath indexPathForItem:c.item inSection:c.section]];
            [movedTo addObject:[NSIndexPath indexPathForItem:c.to inSection:c.section]];
            break;
        default:
            break;
        }
    }
    if (reload) {
        _counts = counts;
        [self reloadData];
        return;
    }
    if (removed.count + inserted.count + movedFrom.count == 0) return;
    void (^batch)(void) = ^{
        [self performBatchUpdates:^{
            self->_counts = counts;
            if (removed.count > 0) [self deleteItemsAtIndexPaths:removed];
            if (inserted.count > 0) [self insertItemsAtIndexPaths:inserted];
            for (NSUInteger i = 0; i < movedFrom.count; i++) [self moveItemAtIndexPath:movedFrom[i] toIndexPath:movedTo[i]];
        }
                       completion:nil];
    };
    if (UIAccessibilityIsReduceMotionEnabled() || !vxui_ios_scroll_animations()) {
        [UIView performWithoutAnimation:batch];
    } else {
        batch();
    }
}

- (void)flush {
    if (self.dead) return;
    if (_needsLayout) {
        _needsLayout = NO;
        _needsReload = YES;
        [self setCollectionViewLayout:list_layout(_look, _columns, [self shownBackground]) animated:NO];
    }
    while (_ops.count > 0) {
        NSArray<void (^)(void)> *ops = [_ops copy];
        [_ops removeAllObjects];
        for (void (^op)(void) in ops) op();
    }
    if (_needsReload) {
        _needsReload = NO;
        [_resized removeAllObjects];
        [self reloadData];
    }
    if (_resized.count > 0) {
        NSArray<VXUIListCell *> *cells = _resized.allObjects;
        [_resized removeAllObjects];
        [UIView performWithoutAnimation:^{
            for (VXUIListCell *c in cells) [c invalidateIntrinsicContentSize];
        }];
    }
}

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
    (void)collectionView;
    return (NSInteger)_counts.count;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView;
    return section >= 0 && (NSUInteger)section < _counts.count ? _counts[(NSUInteger)section].integerValue : 0;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    const vxui_entry *core = vxui_ios_core();
    uint32_t list = (uint32_t)self.tag;
    int32_t section = (int32_t)indexPath.section, item = (int32_t)indexPath.item;
    uint32_t type = core->list_cell_type != NULL ? core->list_cell_type(list, section, item) : 0;
    NSString *reuse = _identifiers[@(type)];
    if (reuse == nil) {
        reuse = [NSString stringWithFormat:@"row%u", type];
        _identifiers[@(type)] = reuse;
        [self registerClass:[VXUIListCell class] forCellWithReuseIdentifier:reuse];
    }
    VXUIListCell *cell = [self dequeueReusableCellWithReuseIdentifier:reuse forIndexPath:indexPath];
    uint32_t id = (uint32_t)cell.tag;
    if (id != 0 && vxui_ios_view(id) != cell) id = 0;
    double width = cell.bounds.size.width;
    if (width <= 0) width = [self.collectionViewLayout layoutAttributesForItemAtIndexPath:indexPath].size.width;
    VXUIListCell *outer_cell = pending_cell;
    VXUIListView *outer_list = pending_list;
    // The core names a cell it doesn't know with a new id.
    pending_cell = cell;
    pending_list = self;
    double h = core->list_bind != NULL ? core->list_bind(list, id, section, item, width) : 0;
    pending_cell = outer_cell;
    pending_list = outer_list;
    cell.rowHeight = h;
    [cell alignSeparator];
    // Lists a row holds may have sent changes; this list's own wait until
    // UIKit has its cells.
    self.binding = YES;
    vxui_ios_flush_lists();
    self.binding = NO;
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView
    didEndDisplayingCell:(UICollectionViewCell *)cell
      forItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionView;
    (void)indexPath;
    uint32_t id = (uint32_t)cell.tag;
    if (self.dead || id == 0 || vxui_ios_view(id) != cell || vxui_ios_applying()) return;
    const vxui_entry *core = vxui_ios_core();
    if (core->list_unbind != NULL) core->list_unbind((uint32_t)self.tag, id);
}
@end

UIView *vxui_ios_claim_cell(uint32_t id) {
    (void)id;
    VXUIListCell *cell = pending_cell;
    if (cell == nil) return [[VXUIListCell alloc] initWithFrame:CGRectMake(0, 0, 0, ESTIMATED_HEIGHT)];
    pending_cell = nil;
    [pending_list adopt:cell];
    return cell;
}

void vxui_ios_resize_cell(UIView *cell, double height) {
    VXUIListCell *c = (VXUIListCell *)cell;
    if (c.rowHeight == height) return;
    c.rowHeight = height;
    UIView *list = c.superview;
    if ([list isKindOfClass:[VXUIListView class]]) [(VXUIListView *)list queueResize:c];
}

bool vxui_ios_list_update(UIView *list, const uint8_t *p, size_t len) {
    if (len < 4) return false;
    uint32_t n;
    memcpy(&n, p, 4);
    if ((len - 4) / sizeof(vxui_list_change) < n) return false;
    VXUIListView *l = (VXUIListView *)list;
    NSData *d = [NSData dataWithBytes:p length:4 + (size_t)n * sizeof(vxui_list_change)];
    __weak VXUIListView *weak = l;
    [l queueOp:^{
        [weak applyChanges:d];
    }];
    return true;
}

void vxui_ios_list_scroll(UIView *list, NSInteger section, NSInteger item, uint8_t flags) {
    VXUIListView *l = (VXUIListView *)list;
    __weak VXUIListView *weak = l;
    [l queueOp:^{
        VXUIListView *s = weak;
        if (section < 0 || item < 0 || (NSUInteger)section >= s.counts.count ||
            item >= s.counts[(NSUInteger)section].integerValue) {
            return;
        }
        [s scrollTo:[NSIndexPath indexPathForItem:item inSection:section] flags:flags];
    }];
}

// Flushes on the next turn of the run loop the changes no host call flushed.
static void schedule_flush(void) {
    if (flush_scheduled) return;
    flush_scheduled = true;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        flush_scheduled = false;
        vxui_ios_flush_lists();
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void vxui_ios_flush_lists(void) {
    if (flushing || vxui_ios_applying()) return;
    flushing = true;
    NSMutableArray<VXUIListView *> *waiting = [NSMutableArray array];
    while (queued.count > 0) {
        NSArray<VXUIListView *> *lists = queued;
        queued = [NSMutableArray array];
        for (VXUIListView *l in lists) {
            if (l.binding) {
                [waiting addObject:l];
                continue;
            }
            l.queued = NO;
            [l flush];
        }
    }
    flushing = false;
    if (waiting.count > 0) {
        [queued addObjectsFromArray:waiting];
        schedule_flush();
    }
}

void vxui_ios_settle_lists(void) {
    vxui_ios_flush_lists();
    for (VXUIListView *l in live_lists.allObjects) {
        if (l.dead || l.window == nil) continue;
        [l layoutIfNeeded];
    }
    vxui_ios_flush_lists();
}

NSArray<UIView *> *vxui_ios_drop_list(UIView *list) {
    VXUIListView *l = (VXUIListView *)list;
    if (l.queued) {
        l.queued = NO;
        [queued removeObject:l];
    }
    [live_lists removeObject:l];
    return [l drop];
}

void vxui_ios_release_lists(void) {
    for (VXUIListView *l in live_lists.allObjects) [l drop];
    [live_lists removeAllObjects];
    [queued removeAllObjects];
    pending_cell = nil;
    pending_list = nil;
}

NSArray<UIView *> *vxui_ios_children(UIView *v) {
    NSArray<UIView *> *screens = vxui_ios_stack_screens(v);
    if (screens != nil) return screens;
    if ([v isKindOfClass:[VXUIListCell class]]) return ((VXUIListCell *)v).contentView.subviews;
    if (![v isKindOfClass:[VXUIListView class]]) return v.subviews;
    VXUIListView *l = (VXUIListView *)v;
    NSMutableArray<UIView *> *cells = [NSMutableArray array];
    for (NSIndexPath *ip in [l.indexPathsForVisibleItems sortedArrayUsingSelector:@selector(compare:)]) {
        UICollectionViewCell *c = [l cellForItemAtIndexPath:ip];
        if (c != nil) [cells addObject:c];
    }
    return cells;
}

UIView *vxui_ios_content(UIView *v) {
    return [v isKindOfClass:[VXUIListCell class]] ? ((VXUIListCell *)v).contentView : v;
}

NSArray<NSNumber *> *vxui_ios_list_snap_offsets(VXUIListView *list, CGFloat near) {
    UIEdgeInsets i = list.adjustedContentInset;
    CGFloat visible = list.bounds.size.height - i.top - i.bottom;
    CGFloat most = fmax(0, list.contentSize.height - visible);
    CGRect around = CGRectMake(0, near - visible, list.bounds.size.width, visible * 3);
    NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithObjects:@0.0, @(most), nil];
    for (UICollectionViewLayoutAttributes *a in [list.collectionViewLayout layoutAttributesForElementsInRect:around]) {
        if (a.representedElementCategory != UICollectionElementCategoryCell) continue;
        CGRect f = a.frame;
        CGFloat y = list.snap == VXUI_CASE_scrollSnap_center ? CGRectGetMidY(f) - visible / 2
                    : list.snap == VXUI_CASE_scrollSnap_end  ? CGRectGetMaxY(f) - visible
                                                             : f.origin.y;
        [offsets addObject:@(fmin(fmax(y, 0), most))];
    }
    return [offsets sortedArrayUsingSelector:@selector(compare:)];
}
