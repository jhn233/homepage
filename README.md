# jhn233 个人主页

个人主页展示「实验解析」和「分音」，提供项目入口、版本动态及 GitHub 联系方式。

- 主页：https://jhn233.github.io/homepage/
- 实验解析：https://jhn233.github.io/homepage/experimentlab/

## 本地预览

在仓库根目录运行 `python3 -m http.server 5188`，打开 `http://localhost:5188/`。实验解析使用 JavaScript 模块，需要通过 HTTP 服务预览。

## 个人主页

主页由 `index.html`、`assets/home.css` 和 `assets/home.js` 组成。日景和夜景使用本地 WebP 插画，主题默认为系统偏好，手动选择保存在浏览器中。英文字体 Plus Jakarta Sans 的授权见 [OFL](assets/OFL.txt)。

## 分音 FenYin

macOS 14.2 及以上版本的菜单栏应用音量控制工具。详见[构建和使用说明](FenYin/)与[测试版下载页](https://github.com/jhn233/homepage/releases/tag/fenyin-v1.0.0-beta.1)。

## 实验解析 ExperimentLab

主页「项目」区提供实验解析入口，网页文件位于 `experimentlab/`，无需构建或后端。

- CSV / TXT / TSV 导入、粘贴和手动编辑，可选择 X / Y 列。
- 线性、2–5 次多项式、指数、对数、幂函数、倒数共六种模型，以及九组示例数据。
- 异常值标记、SVG 图表下载、CSV 导出、完整 HTML 报告与浏览器打印保存 PDF。
- 数据与计算均在当前浏览器中处理，localStorage 自动保存，未加入数据上传接口。重要记录请及时导出 CSV。
- 从 Sites 地址迁移时，请先导出 CSV，再导入新地址。不同网站来源下的本地记录相互隔离。

## 发布与维护

GitHub 仓库 Settings → Pages 已设置为 Deploy from a branch，分支 `main`、目录 `/ (root)`。更新此分支中的主页或 `experimentlab/` 文件后会自动发布。发布新版本时，在 `index.html` 中更新项目链接和最近动态。

原配置中的自定义域名 `jhn233.dpdns.org` 存在 DNS / HTTPS 配置问题，因此目前使用 GitHub 默认 HTTPS 地址。若以后需要重新绑定，请先按 GitHub Pages 文档配置域名 DNS，再到 Pages 设置中保存 Custom domain。
