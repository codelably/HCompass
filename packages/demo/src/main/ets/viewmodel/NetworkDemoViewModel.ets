import { Container } from '@core/di';
import { BaseNetWorkViewModel } from "@core/base";
import { Goods } from "@shared/types";
import { NetworkResult } from "@core/network";
import { IGoodsRepository, GOODS_REPOSITORY_KEY } from "../services/IGoodsRepository";

/**
 * @file Network Demo 示例页 ViewModel
 * @author Joker.X
 */
@ObservedV2
export default class NetworkDemoViewModel extends BaseNetWorkViewModel<Goods> {
  constructor(container: Container) {
    super();
    this.repository = container.resolve<IGoodsRepository>(GOODS_REPOSITORY_KEY);
  }

  /**
   * 商品仓库
   */
  private readonly repository: IGoodsRepository;

  /**
   * 请求商品详情数据
   * @returns {Promise<NetworkResponse<Goods>>} 网络请求 Promise
   */
  protected requestRepository(): Promise<NetworkResult<Goods>> {
    return this.repository.getGoodsInfo("1");
  }
}
