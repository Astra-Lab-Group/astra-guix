# astra-guix

[English](README.md) | 中文

> Astra Lab Group 公开项目所用的 Guix channel。

<div align="center">

[![License](https://badgen.net/github/license/Astra-Lab-Group/astra-guix)](LICENSE)
[![Stars](https://badgen.net/github/stars/Astra-Lab-Group/astra-guix)](https://github.com/Astra-Lab-Group/astra-guix)
[![Last commit](https://badgen.net/github/last-commit/Astra-Lab-Group/astra-guix)](https://github.com/Astra-Lab-Group/astra-guix)
[![Star history](https://api.star-history.com/svg?repos=Astra-Lab-Group/astra-guix&type=Date)](https://star-history.com/#Astra-Lab-Group/astra-guix&Date)

</div>

---

## 这是什么

一个 **Guix channel**：一个 Git 仓库，其根目录会被 `guix pull` 加入 Guile 的
load path，因此它承载的包模块在此后任何 `guix` 命令中都可被找到。

它发布的是组织公开项目安装与可复现构建所需的东西：上游 Guix 没有收录的软件的
包定义，以及这些定义共享的模块骨架。

它**不是**机队配置仓库。机器定义、特定主机集合的 channel 钉版本、部署清单
存放在别处，且不在此发布；本 channel 描述的是**项目是什么**，从不是**它们
在哪运行**。

## 状态

**一个主题，三条线：`pnpm-11.28`、`pnpm-12.16`、`pnpm-12.21`。** 本 channel 开张时
定的规矩是，第一个包在它所打包的项目达到产出发布物的里程碑时到来。`astra-norma`
已发布 `0.1.0`，它的门禁需要 pnpm，而上游 Guix 并未收录。收录三条线是因为三条都
在用——harness 的 lockfile 钉住 11.28.5，而它的两个插件是按 12.x 系列写的——消费
方点名自己要的那条线，于是版本升级是改那个消费方，而不是动所有共用一个绑定的人。
下面几节仍是后续内容要遵守的契约，不是对已存在内容的描述。

## 使用

把这个 channel 与默认项一起加入 `~/.config/guix/channels.scm`：

```scheme
(cons (channel
        (name 'astra-guix)
        (url "https://github.com/Astra-Lab-Group/astra-guix.git")
        (branch "master"))
      %default-channels)
```

然后拉取一次：

```sh
guix pull
guix describe          # astra-guix channel 必须带着一个 commit 出现
```

`guix describe` 才是检查，不是 `pull`：一个写在了文件里却在输出中缺席的 channel
并未被读取，原因几乎总是 URL 或分支解析不了。

## 针对一份 checkout 开发

在推送之前测试一个定义，不需要修改 channel 文件——`-L` 让一次求值指向一个工作树：

```sh
guix build -L /path/to/astra-guix <package>
```

一个定义可以发布的判据是：该构建成功、包能安装、且 `synopsis`/`description`
通过 `guix lint`。

## 约定

| 规则 | 理由 |
|:--|:--|
| 模块命名空间为 `(astra packages …)` | `astra` 是本 channel 在 Guile 全局模块空间中的命名空间；之外的名字会与其他 channel 碰撞 |
| 按主题分模块，而非按包分模块 | 一个包的依赖通常就是它的邻居 |
| 定义钉住上游 commit 与其哈希 | 解析一个移动目标（即不钉版本）的 channel 不可复现 |
| `master` 是发布分支 | Guix 自身的惯例，也是 channel 条目默认匹配的分支 |
| 不含任何机器专属取值 | 一个知道主机名的包定义无法被发布 |

## 许可证

AGPL-3.0-or-later。见 [LICENSE](LICENSE)。

包定义携带其所打包软件的许可证；本仓库的许可证覆盖这些定义本身。
