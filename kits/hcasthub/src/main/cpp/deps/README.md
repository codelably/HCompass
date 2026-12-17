# ARM64 静态依赖

这两份预编译库与头文件沿用原接收模块的 OpenHarmony sysroot 构建结果，供 `arm64-v8a` 链接使用。原接收模块的来源版本为 `4ee7c7976f21709682ba43451aaab12f8c125c6b`。

| 文件 | 上游源码版本 | SHA-256 |
| --- | --- | --- |
| libcrypto.a | OpenSSL 3.0.13，Ubuntu 3.0.13-0ubuntu3.16 | `bd3013ab7440afd6bc788151bc73ad4c0952a6834a474c6add7f7a2638b884e6` |
| libplist.a | libplist 2.3.0，Ubuntu 2.3.0-1~exp2build2 | `5a1afd30030c4769f6025a07c87b211fd8801e5d3a551c28a3f76e59c2872c56` |

[许可文本](../../../../licenses/) 随模块保存。上表用于核对文件身份。公开分发前还需核对对应源码、补丁和构建步骤的交付方式，确保与实际打入 HAR 的二进制一致。
