# 布偶猫 3D 模型

<img src="../docs/img/model.jpg" alt="同一只猫：站着、坐着、伸懒腰" width="100%">

一只带绒毛、骨骼和 10 个动作的胖布偶猫，**免费拿去用**：做游戏、视频、网页、课程、商业项目都可以，也可以改。[在网页上转着看](https://lin-pycom.github.io/ragdoll-pet/#model)。

## 下载
| 文件 | 适合 | 内容 |
|---|---|---|
| [ragdoll-cat-full.zip](https://github.com/lin-pycom/ragdoll-pet/releases/latest/download/ragdoll-cat-full.zip)（109 MB，解压后 309 MB） | 渲染、近景 | **和 Mac 版同一只**：绒毛 49.9 万根（449 万三角），一根不减 |
| [ragdoll-cat.glb](https://github.com/lin-pycom/ragdoll-pet/releases/latest/download/ragdoll-cat.glb)（74 MB） | 渲染、电脑游戏 | 皮肤 21 万三角，绒毛 17 万根（85 万三角） |
| [ragdoll-cat-light.glb](https://github.com/lin-pycom/ragdoll-pet/releases/latest/download/ragdoll-cat-light.glb)（11 MB） | 自己做毛发，或只要外形 | 只有皮肤、眼睛、胡须，没有绒毛 |
| [cat.glb](../docs/model/cat.glb)（9 MB） | 网页 | 绒毛 8 万根，meshopt 压缩，要支持 `EXT_meshopt_compression` 的加载器 |

## 里面有什么
- **动作**：`idle` 站着、`walk` 走、`run` 跑、`sit` 坐、`lie` 趴、`sleep` 睡、`stretch` 伸懒腰、`groom` 舔爪、`paw` 扒拉、`lifted` 被拎起来。都能循环；走和跑是原地的。
- **原地走要配多快**：猫高算 1，`walk` 每秒前进 0.39，`run` 每秒 1.51，这样脚不打滑。
- **骨骼**：31 根，父子层级。每根下面多挂一个同名 `_skin` 的末端关节，只负责缩放；自己做动作时动没有 `_skin` 的那根。
- **表情**：形变 `blink`，0 睁眼，1 闭眼。
- **尺寸和朝向**：身高约 1 个单位，脚底在 0，Y 朝上，脸朝 +Z（glTF 标准）。

## 在 Blender 里用
文件 → 导入 → glTF 2.0。Blender 5.3 实测可用。
毛色存在顶点颜色里，没有贴图。如果导入后是白的，在 `skin` 和 `fur` 的材质里加一个“颜色属性”节点，选第一个颜色，接到“基础色”。

## 在别的地方用
- **网页**：model-viewer、three.js 都行，本项目的网页就是现成例子。
- **Unity**：先装官方的 glTFast 插件再导入。我们还没实测过，遇到问题欢迎提 issue。

## 知道的不足
- 标准版和网页版的绒毛比应用里少一些、粗一些，因为每根毛都是真的三角形，太多了游戏和网页带不动。满毛版的毛和应用里一样多，导入 Blender 约 20 秒。
- 毛的光泽由你用的软件决定，应用里有专门写的毛发光照，所以同一只猫在别处看会有点不同。
- 坐、趴、睡时，贴地的毛会略微穿到地面以下，应用里是用着色器压平的。
- 舔爪时没有舌头。

## 许可
[知识共享 署名 4.0 国际（CC BY 4.0）](LICENSE)：可以自由使用、修改、商用，**要写明出处**。照抄这一句就行：

> 布偶猫模型：lin-pycom，https://github.com/lin-pycom/ragdoll-pet ，CC BY 4.0

改过的话，顺带说一声改了。

**来源要讲清楚**：最初的身形是用腾讯混元 3D 2.0 生成的（AI 生成内容），之后的外形、五官、花纹、绒毛、尾巴、骨骼和动作都由本项目的脚本重做。腾讯的许可写明不对生成结果主张权利，同时也写了不能用生成结果去改进其他 AI 模型，而且那份许可不覆盖欧盟、英国和韩国。拿去训练 AI，或在这些地方做正式的商业用途，请先看[原文](https://github.com/Tencent-Hunyuan/Hunyuan3D-2/blob/main/LICENSE)。
