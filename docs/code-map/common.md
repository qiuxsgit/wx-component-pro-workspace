# 公共 Go 库

路径相对 [wx-component-pro-common](../../wx-component-pro-common/README.md)。[go.mod](../../wx-component-pro-common/go.mod) 声明模块 `gitee.com/qiuxsgit/wx-component-pro-common`。各包仅依赖标准库，修改前先读[开发规范](../../wx-component-pro-common/CLAUDE.md)。

| 能力 | 文件 | 接口及约定 |
| --- | --- | --- |
| 密钥签发 | `accesskey/key.go` | `Issue` 校验客户端 P-256 临时公钥并派生 AccessSecret。调用方加密保存密钥，只向客户端返回 AccessKey 和服务端临时公钥。 |
| 请求签名和验签 | `accesskey/signature.go` | `NewSigner`、`Signer.Sign` 设置请求头。`Parse` 校验格式与时间窗口，`Signature.Verify` 校验原始正文签名。调用方验签成功后按密钥和随机数原子去重 `NonceTTL`。 |
| 凭据加密 | `secretbox/secretbox.go` | `New`、`Box.Seal`、`Box.Open`、`ErrDecrypt`。主密钥由各服务提供。 |
| 主键取号 | `idgen/idgen.go` | `New` 保留 `wxcp:idseq:`，`NewWithPrefix` 可指定完整前缀。`Generator.Next` 和 `Generator.Insert` 使用调用方注入的 `Counter.Incr`。 |

## 服务商调用入口

路径相对 [wx-component-pro-server](server.md)。版本固定在 `go.mod` 和 `go.sum`。

- `internal/userapi/access_keys.go` 的 `saveAccessKey` 和 `exchangeAccessKey` 调用公共库。账号范围由 `internal/tenant/access_keys.go` 校验，随机数由服务商缓存的 `SetNX` 登记。
- `cmd/server/main.go`、`cmd/admin-cli/main.go` 装配取号器和加密组件。服务商继续使用原有计数器键和加密主密钥。

## OA 调用入口

`wx-component-pro-oa-server/internal/provider/` 使用签名客户端；`internal/openkey/` 使用验签、P-256 密钥协商和凭据加密；`cmd/server/main.go` 装配 `wxcp:oa:idseq:`。
