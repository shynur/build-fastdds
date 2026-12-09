# 补丁

两类, 施加时机与施加者各不相同:

- `fastcdr-in-class-explicit-spec.patch`: 供 `scripts/apply-patch.bash` 在编译前按需施加,
  只服务于「用 clang 编译测试用例」这一场景.
- `urpc2-client-*.patch`: 供 `scripts/apply-generated-patches.bash` 在
  `scripts/gen-types.bash` 生成 urpc2 客户端之后施加, 是对生成代码的**正确性修复**,
  必须始终生效.

## `fastcdr-in-class-explicit-spec.patch`

只改 Fast-CDR 公共头 `config.h.in` 一处: 让 `TEMPLATE_SPEC` 宏在 clang 下也展开为空.

- **为何需要**: 原始定义在 clang 下会展开成「类内 `template<>` 显式特化」, 而 `clang-6`
  会拒绝, 报 `error: explicit specialization ... in class scope`.
- **对 `g++` 是 no-op**: 对用 `g++` 编译库本身而言, 补丁前后展开结果完全相同 -- 即便打了补丁,
  也绝不会改变 `g++` 构建出的库.

## 何时施加

补丁针对 `clang-6` 写死: `apply-patch.bash` 仅在 `test-cxx` 为 `clang-6` 时打补丁, 由
`source/config.ini` 的配置判断, 不做现场探测.

> 补充:
> 在 **arm64** 上, `clang-6` 会**错误编译** Fast DDS 生成的类型支持代码, 运行期抛
> `std::bad_function_call` 崩溃.

## `urpc2-client-pending-registration.patch`

改 `projects/urpc2/src/types/processorClient.cxx` (fastddsgen 生成的客户端) 两处:
`send_request_with_promise()` 与 `send_request_with_reader()` 都改为**持 `mtx_` 跨越
`send_request()` 与 `pending_results_` 登记**.

- **为何需要**: 生成代码原本先 `send_request()`, 返回后才在锁内登记 `pending_results_`.
  回包由客户端自己的接收线程处理 (`run()` -> `take_reply()` -> `process_reply()`); 若回包
  在登记之前到达, `process_reply()` 在 `pending_results_` 里查不到该 sample identity,
  就把这条**已经从 reader 取走**的回包静默丢弃.  调用方于是等满 timeout
  (`urpc2_rbk` 默认 30000 ms) 后抛 `urpc2::Timeout`, 而服务端那边任务其实已经执行成功.
- **为何无死锁**: `mtx_` 是 `ProcessorClient` 的私有成员, Fast DDS 的线程/回调从不碰它;
  接收线程只在 `process_reply()` 里取 `mtx_`, 且此时 `take_reply()` 已返回, 不持有任何
  DDS 锁.  发送方是 `mtx_` -> DDS 写端/匹配锁, 接收方是「DDS 读端锁用完即放」-> `mtx_`,
  不存在反向边, 因此无环.  `urpc2` 自己的 `send_mutex` 在 `router()` 之前获取
  (`send_mutex` -> `mtx_`), 接收线程不取 `send_mutex`, 同样无环.
- **代价**: 发送方持锁期间, 该 client 其它在途调用的回包要等.  回包 reader 是
  `KEEP_LAST` 且深度为 `2 * URPC2_CLIENT_THREADS`, 而在途调用数由 `CallSlot` 压在
  `URPC2_CLIENT_THREADS` 以内, 故单个 server 时积压的回包数不会超过深度, 不会被淘汰;
  多个同名 server 同时应答同一次调用时上界变为 `server 数 * 在途数`, 是唯一残留风险.
- **上游状态**: 该模板在 eProsima/Fast-DDS-Gen (`src/main/java/com/eprosima/fastdds/idl/
  templates/ClientSource.stg`), 本仓库不含生成器模板; 本补丁是本地覆盖, 上游未修.

## `urpc2-client-unmatched-reply-log.patch`

在 `urpc2-client-pending-registration.patch` 之后施加.  给 `process_reply()` 补一个
`else` 分支: 查不到对应 `pending_results_` 条目时, 往 stderr 打一行
(`[urpc2] reply dropped: no pending request for sample identity <id>`), 而不是静默丢弃.

- **为何需要**: 丢弃路径此前完全没有输出, 现场只能看到「服务端成功 + 调用方 30 s 超时」,
  两者对不上.  有这行日志, 下次现场就能直接判定是不是这条路径.
- **不改行为**: 仅在原本静默丢弃的分支上加一行日志, 投递/丢弃/擦除逻辑不变.
- **可能良性触发**: 同名实例都会应答同一次调用, 只有先到的回复被消费, 其余回复本来就会
  走到这个分支.  因此该行日志不等于故障, 但它把「回包先于登记」这一类问题暴露出来.

## `urpc2-client-*.patch` 何时施加

`gen-types.bash` 在生成 `processor.idl` 的产物之后调用 `apply-generated-patches.bash`,
按 `PATCHES` 数组里的顺序逐个施加; 已应用的跳过, **打不上则失败退出** (不静默放过,
否则 CI 会带着未修复的客户端一路绿灯).
