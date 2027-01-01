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
/// 功能设置等全屏子页呈现时隐藏主面板，避免双层面板叠着；子页关闭后恢复。
- (void)setPanelHidden:(BOOL)hidden;
+ (void)refreshAppearance;

+ (BOOL)dismissFloatingDockIfNeededWithCompletion:(void(^)())completion;
+ (void)presentFloatingDockIfNeeded;

@end
