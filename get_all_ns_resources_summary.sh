#!/bin/bash
set -e
script_dir="$(cd "$(dirname "$0")" && pwd)"
pod_summary_script="$script_dir/get_pod_resources_summary.sh"
output_file="ns_resources_summary.csv"
namespaces=()
while read -r ns; do
  namespaces+=("$ns")
done < <(kubectl get ns -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
declare -a cpu_req_array
declare -a cpu_lim_array
declare -a mem_req_array
declare -a mem_lim_array
declare -a cpu_usage_array
declare -a mem_usage_array
declare -a pvc_array
for ns in "${namespaces[@]}"; do
  if summary_line=$("$pod_summary_script" "$ns" summary 2>/dev/null); then
    IFS=, read -r cpu_request_sum cpu_limit_sum memory_request_sum memory_limit_sum cpu_usage_sum memory_usage_sum pvc_request_sum <<< "$summary_line"
  else
    cpu_request_sum=0
    cpu_limit_sum=0
    memory_request_sum=0
    memory_limit_sum=0
    cpu_usage_sum=0
    memory_usage_sum=0
    pvc_request_sum=0
  fi

  cpu_req_array+=("$cpu_request_sum")
  cpu_lim_array+=("$cpu_limit_sum")
  mem_req_array+=("$memory_request_sum")
  mem_lim_array+=("$memory_limit_sum")
  cpu_usage_array+=("$cpu_usage_sum")
  mem_usage_array+=("$memory_usage_sum")
  pvc_array+=("$pvc_request_sum")
done
{
  printf "NS"
  for ns in "${namespaces[@]}"; do
    printf ",%s" "$ns"
  done
  printf ",Summary,汇总\n"
  sum=0
  printf "CPU请求总量 (m)"
  for v in "${cpu_req_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1000" | bc)
  printf ",%s,%svCPU\n" "$sum" "$sum_human"
  sum=0
  printf "CPU限制总量 (m)"
  for v in "${cpu_lim_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1000" | bc)
  printf ",%s,%svCPU\n" "$sum" "$sum_human"
  sum=0
  printf "内存请求总量 (Mi)"
  for v in "${mem_req_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1024" | bc)
  printf ",%s,%sG\n" "$sum" "$sum_human"
  sum=0
  printf "内存限制总量 (Mi)"
  for v in "${mem_lim_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1024" | bc)
  printf ",%s,%sG\n" "$sum" "$sum_human"
  sum=0
  printf "CPU实际使用量 (m)"
  for v in "${cpu_usage_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1000" | bc)
  printf ",%s,%svCPU\n" "$sum" "$sum_human"
  sum=0
  printf "内存实际使用量 (Mi)"
  for v in "${mem_usage_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum / 1024" | bc)
  printf ",%s,%sG\n" "$sum" "$sum_human"
  sum=0
  printf "PVC（Gi）"
  for v in "${pvc_array[@]}"; do
    printf ",%s" "$v"
    sum=$(echo "$sum + $v" | bc)
  done
  sum_human=$(echo "scale=2; $sum" | bc)
  printf ",%s,%sG\n" "$sum" "$sum_human"
} > "$output_file"
echo "CSV输出: $output_file"
