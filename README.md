# k8s-resources-stats

一组基于 `kubectl` 的 Bash 脚本，用于统计 Kubernetes 命名空间内（或所有命名空间）Pod/工作负载的资源 Request/Limit、实际使用量（`kubectl top`）以及 PVC 申明容量，并输出到控制台或 CSV，便于做容量评估与资源治理排查。

## 依赖

- bash
- kubectl（已配置好 kubeconfig 与权限）
- jq
- bc
- 可选：metrics-server（或等价的 metrics API），用于 `kubectl top pod`

## 快速开始

```bash
chmod +x *.sh
```

### 按 Pod 统计（推荐）

```bash
./get_pod_resources_summary.sh <namespace>
```

输出 CSV：

```bash
./get_pod_resources_summary.sh <namespace> csv
```

只输出汇总（用于自动化/二次处理）：

```bash
./get_pod_resources_summary.sh <namespace> summary
```

### 按工作负载模板统计（Deployment/StatefulSet/DaemonSet）

```bash
./get_resources_summary.sh <namespace>
```

### 统计所有命名空间并生成汇总矩阵 CSV

```bash
./get_all_ns_resources_summary.sh
```

默认生成 `ns_resources_summary.csv`。

## 脚本说明

### get_pod_resources_summary.sh

用途：以 Pod 为粒度，逐容器输出资源配置，并给出命名空间级别汇总。

用法：

```bash
./get_pod_resources_summary.sh <namespace> [csv|console|summary]
```

- `console`（默认）：控制台表格 + 汇总信息
- `csv`：写入 `pod_resources_<namespace>.csv`，并在文件末尾追加汇总信息
- `summary`：输出一行逗号分隔的汇总值（便于脚本调用）

汇总行字段（`summary` 模式）：

```text
cpu_request_sum,cpu_limit_sum,memory_request_sum,memory_limit_sum,cpu_usage_sum,memory_usage_sum,pvc_request_sum
```

单位约定：

- CPU：m（millicores）
- 内存：Mi
- PVC：Gi

说明：

- 如果集群无法执行 `kubectl top pod`，脚本会跳过实际使用量相关统计，并提示 Warning。
- 对于未设置 `resources` 的容器，会标记为“未设置资源”，且不会计入 request/limit 汇总。

### get_resources_summary.sh

用途：以工作负载模板为粒度（Deployment/StatefulSet/DaemonSet），从 `.spec.template.spec.containers[].resources` 提取 request/limit 并汇总命名空间总量。

用法：

```bash
./get_resources_summary.sh <namespace>
```

说明：

- 仅统计工作负载模板中的配置，不包含实际使用量（`top`）与 PVC。

### get_all_ns_resources_summary.sh

用途：遍历所有命名空间，调用 `get_pod_resources_summary.sh <ns> summary` 获取各命名空间汇总，并生成横向对比的矩阵 CSV。

用法：

```bash
./get_all_ns_resources_summary.sh
```

输出：

- `ns_resources_summary.csv`

说明：

- 需要具备跨命名空间读取 pod/pvc 以及 `top` 的权限，否则对应命名空间会回落为 0。

## 常见问题

### 1) 为什么看不到“实际使用量”？

`kubectl top pod` 依赖 metrics API（通常由 metrics-server 提供）。如果集群未部署或权限不足，会出现无法获取的情况，此时脚本仍会输出 request/limit 与 PVC 汇总。

### 2) CPU/内存单位如何换算？

- CPU：`1` 表示 1 核，脚本统一换算为 `m`（例如 `0.5` → `500m`）
- 内存：支持 `Ki/Mi/Gi/Ti`，脚本统一换算为 `Mi`

