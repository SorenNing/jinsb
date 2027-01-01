//
//  ADDataViewController.h
//  AppData
//
//  Created by Fouad Raheb on 6/29/20.
//

#import <UIKit/UIKit.h>
#import "Classes/Model/ADAppData.h"

@class ADVersionListView;

@interface ADDataViewController : UIViewController

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITableView *moreTableView;
@property (nonatomic, strong, readonly) ADVersionListView *versionListView;

@property (nonatomic, assign) BOOL dockDismissed;

- (instancetype)initWithAppData:(ADAppData *)data;

+ (void)presentControllerFromSBIconView:(SBIconView *)iconView;

- (void)switchTableViews;
- (void)showVersionList:(ADVersionListView *)list;
- (BOOL)canHandleVersionRequestFromList:(ADVersionListView *)list;

- (void)dismiss;
/// 功能设置内嵌在主面板玻璃容器内呈现（替换面板内容，标题+右上角❌在导航栏），
/// 不隐藏主面板、不另起全屏页；点❌回到主面板内容。
- (void)showEmbeddedSettings:(UIViewController *)settings;
+ (void)refreshAppearance;

+ (BOOL)dismissFloatingDockIfNeededWithCompletion:(void(^)())completion;
+ (void)presentFloatingDockIfNeeded;

@end
