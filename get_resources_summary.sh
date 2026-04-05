#!/bin/bash

# 获取命令行参数
NAMESPACE=$1

if [[ -z "$NAMESPACE" ]]; then
  echo "Usage: $0 <namespace>"
  exit 1
fi

# 临时文件用于存储中间结果
temp_file=$(mktemp)
summary_file=$(mktemp)

# 清理函数，在脚本退出时删除临时文件
cleanup() {
  rm -f "$temp_file" "$summary_file"
}
trap cleanup EXIT

# 函数：提取并汇总资源
extract_and_sum_resources() {
  kind=$1
  json_data=$(kubectl get "$kind" -n "$NAMESPACE" -o json 2>/dev/null)
  if [[ $? -ne 0 || "$(echo "$json_data" | jq -r '.items | length')" -eq 0 ]]; then
    return
  fi

  echo "$json_data" | jq -r --arg kind "$kind" '
    .items[] |
    {
      Kind: $kind,
      Name: .metadata.name,
      Containers: (.spec.template.spec.containers[]? |
        {
          Name: .name,
          CPU_Request: (.resources.requests.cpu // "0"),
          CPU_Limit: (.resources.limits.cpu // "0"),
          Memory_Request: (.resources.requests.memory // "0Mi"),
          Memory_Limit: (.resources.limits.memory // "0Mi")
        }
      )
    } |
    .Kind + " " + .Name + " " +
    (.Containers | .Name + " " +
    .CPU_Request + " " +
    .CPU_Limit + " " +
    .Memory_Request + " " +
    .Memory_Limit)
  ' >> "$temp_file"
}

# 提取各类资源
echo "Fetching resources in namespace: $NAMESPACE"
extract_and_sum_resources "deployment"
extract_and_sum_resources "statefulset"
extract_and_sum_resources "daemonset"

# 解析资源字符串并汇总
awk '
function convert_to_milli(cpu) {
  if (cpu ~ /m$/) return cpu+0;
  return cpu*1000;
}
function convert_to_mib(mem) {
  if (mem ~ /Ki$/) return (mem+0)/1024;
  if (mem ~ /Mi$/) return mem+0;
  if (mem ~ /Gi$/) return (mem+0)*1024;
  if (mem ~ /Ti$/) return (mem+0)*1024*1024;
  return mem/1024/1024; # 默认为字节
}
{
  kind = $1; name = $2; container = $3;
  cpu_req = convert_to_milli($4);
  cpu_lim = convert_to_milli($5);
  mem_req = convert_to_mib($6);
  mem_lim = convert_to_mib($7);

  # 累加每种资源的请求和限制
  cpu_request_sum += cpu_req;
  cpu_limit_sum += cpu_lim;
  memory_request_sum += mem_req;
  memory_limit_sum += mem_lim;

  # 打印每个容器的详细信息
  printf "%-15s %-20s %-20s CPU Request: %-10s CPU Limit: %-10s Memory Request: %-10s Memory Limit: %-10s\n", \
    kind, name, container, $4, $5, $6, $7
}
END {
  # 汇总输出
  printf "\n%-15s %-40s CPU Request: %-10.2fm CPU Limit: %-10.2fm Memory Request: %-10.2fMi Memory Limit: %-10.2fMi\n", \
    "SUMMARY", "(Total in namespace)", cpu_request_sum, cpu_limit_sum, memory_request_sum, memory_limit_sum
}
' "$temp_file" > "$summary_file"

# 打印结果
cat "$summary_file"

