# ZIP 测试夹具

`zipcrypto.zip` 于 2026-12-03 使用 macOS 系统 `/usr/bin/zip`（Info-ZIP）生成，密码 `test-password`。内含自有虚构文本 `hello.txt`，内容为 `independent ZipCrypto fixture` 加换行。

它用于独立于 Dart 编码器的传统 ZipCrypto 解密验证；AES 样本在单元测试中用虚构文件密码临时生成。两者均无真实数据，不作为安全凭据。
