import { BaseViewModel } from "@core/base";
import { Container, CoreServiceKeys } from "@core/di";
import { DEMO_NAV_SVC_KEY, IDemoNavSvc } from "@shared/contracts";
import { NavigationService } from "@core/navigation";
import { ExpandCardItem } from "../models/ExpandCardItem";

/**
 * @file 扩展页面 ViewModel
 * @author Joker.X
 */
@ObservedV2
export default class ExpandViewModel extends BaseViewModel {
  /**
   * 扩展模块卡片数据
   */
  private readonly demoCards: ExpandCardItem[] = [
    {
      title: $r("app.string.main_expand_safe_area_title"),
      description: $r("app.string.main_expand_safe_area_desc"),
      onClick: () => {
        const DemoNavigator = this.container.tryResolve<IDemoNavSvc>(DEMO_NAV_SVC_KEY);
        DemoNavigator?.toSafeAreaDemo()
      }
    },
    {
      title: $r("app.string.main_expand_screen_adapt_title"),
      description: $r("app.string.main_expand_screen_adapt_desc"),
      onClick: () => {
        const DemoNavigator = this.container.tryResolve<IDemoNavSvc>(DEMO_NAV_SVC_KEY);
        DemoNavigator?.toScreenAdaptDemo()
      }
    }
  ];
  private readonly baseCards: ExpandCardItem[] = [
    {
      title: $r("app.string.main_expand_immersive_light_title"),
      description: $r("app.string.main_expand_immersive_light_desc"),
      onClick: () => {
        this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService)
          ?.navigateTo('ImmersiveLightView');
      }
    },
    {
      title: $r("app.string.main_expand_adaptive_tab_title"),
      description: $r("app.string.main_expand_adaptive_tab_desc"),
      onClick: () => {
        this.container.tryResolve<NavigationService>(CoreServiceKeys.NavigationService)
          ?.navigateTo('AdaptiveTabView');
      }
    }
  ];

  @Trace
  readonly cards: ExpandCardItem[];

  private readonly container: Container;

  constructor(container: Container) {
    super();
    this.container = container;
    this.cards = container.has(DEMO_NAV_SVC_KEY) ?
      this.demoCards.concat(this.baseCards) : this.baseCards;
  }
}
