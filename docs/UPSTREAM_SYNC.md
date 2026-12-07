# 上游流程对照

本次对照基于 [DanXi Flutter `378ab57`](https://github.com/DanXi-Dev/DanXi/tree/378ab5714aed00f99c9b5161a5cc99877ef7286a) 与 [DanXi Swift `864d29f`](https://github.com/DanXi-Dev/DanXi-swift/tree/864d29f7f336e2c2ba79bab7c7782067eb598d21)。按 [移植流程](MAINTAINING.md#上游变化的移植流程) 更新受影响的条目和验证结果。

| 流程 | 上游参考 | 鸿蒙实现与验证重点 |
| --- | --- | --- |
| 本科学期与课表 | [教务课表读取](https://github.com/DanXi-Dev/DanXi/blob/378ab5714aed00f99c9b5161a5cc99877ef7286a/lib/repository/fdu/time_table_repository.dart)、[周日周次修正 #715](https://github.com/DanXi-Dev/DanXi/pull/715) | [TimetableRepository](../entry/src/main/ets/repository/TimetableRepository.ets) 与 [JwglRepository](../entry/src/main/ets/repository/JwglRepository.ets) 共用教务学期和课程数据。验证服务端默认学期、手动日期与历史快照，以及合法空课表和响应格式异常的缓存行为。 |
| 茶楼搜索与分页 | [论坛请求](https://github.com/DanXi-Dev/DanXi/blob/378ab5714aed00f99c9b5161a5cc99877ef7286a/lib/repository/forum/forum_repository.dart) | [ForumRepository](../entry/src/main/ets/repository/ForumRepository.ets) 保留各接口的分页语义。鸿蒙搜索支持截止日期，首页、后续分页和重试使用同一秒级时间。验证响应校验失败时保留已显示的内容与原分页位置。 |
| 校园认证与茶楼选路 | [FudanSession](https://github.com/DanXi-Dev/DanXi/blob/378ab5714aed00f99c9b5161a5cc99877ef7286a/lib/repository/fdu/neo_login_tool.dart)、[WebVPN 选路](https://github.com/DanXi-Dev/DanXi/blob/378ab5714aed00f99c9b5161a5cc99877ef7286a/lib/util/webvpn_proxy.dart) | [FduRepository](../entry/src/main/ets/repository/FduRepository.ets) 与 [ForumNetwork](../entry/src/main/ets/common/ForumNetwork.ets) 使用 ArkWeb 和系统安全存储，按账号和网络维护选路。验证读取与写操作的重试边界、账号切换及失败后的显式重试。 |
| 课评目录和详情 | [Flutter 课评仓库](https://github.com/DanXi-Dev/DanXi/blob/378ab5714aed00f99c9b5161a5cc99877ef7286a/lib/repository/danke/curriculum_board_repository.dart)、[Swift 课评接口](https://github.com/DanXi-Dev/DanXi-swift/blob/864d29f7f336e2c2ba79bab7c7782067eb598d21/DanXi%20Kit/Requests/CurriculumAPI.swift) | [CourseReviewRepository](../entry/src/main/ets/repository/CourseReviewRepository.ets) 与 [CourseReviewWire](../entry/src/main/ets/model/CourseReviewWire.ets) 使用 Swift 空关键词目录和 Flutter 搜索路径。验证按账号保存目录、首进检查、手动刷新，以及旧摘要无法覆盖新结果。 |

不同网络、真实校园账号和设备验证的完成情况随 [版本说明](RELEASE_NOTES.md) 记录。
