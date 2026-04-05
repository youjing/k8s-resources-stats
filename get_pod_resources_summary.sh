#!/bin/bash

# 获取命令行参数
NAMESPACE=$1
OUTPUT_FORMAT=$2

if [[ -z "$NAMESPACE" ]]; then
  echo "Usage: $0 <namespace> [csv|console|summary]"
  echo "  namespace: Kubernetes namespace to analyze"
  echo "  output_format: Optional, 'csv' for CSV output, defaults to console output. 'summary' outputs a single CSV line of totals."
  exit 1
fi

# 如果未指定输出格式，默认为console
if [[ -z "$OUTPUT_FORMAT" ]]; then
  OUTPUT_FORMAT="console"
fi

# 临时文件用于存储中间结果
temp_file=$(mktemp)
summary_file=$(mktemp)
top_file=$(mktemp)
usage_data_file=""

# 清理函数，在脚本退出时删除临时文件
cleanup() {
  rm -f "$temp_file" "$summary_file" "$top_file" "$usage_data_file"
}
trap cleanup EXIT
if [[ "$OUTPUT_FORMAT" != "summary" ]]; then
  echo "Fetching pods in namespace: $NAMESPACE"
fi

# 获取命名空间中的所有Pod
kubectl get pods -n "$NAMESPACE" -o json > "$temp_file"

# 检查是否成功获取Pod
if [[ $? -ne 0 ]]; then
  echo "Error: Failed to get pods in namespace $NAMESPACE"
  exit 1
fi

# 处理Pod数据并提取资源信息
cat "$temp_file" | jq -r '.items[] | {
  Name: .metadata.name,
  Status: .status.phase,
  Containers: (.spec.containers[] | {
    Name: .name,
    HasResources: (if .resources then true else false end),
    CPU_Request: (.resources.requests.cpu // "未设置"),
    CPU_Limit: (.resources.limits.cpu // "未设置"),
    Memory_Request: (.resources.requests.memory // "未设置"),
    Memory_Limit: (.resources.limits.memory // "未设置")
  })
} | "\(.Name),\(.Status),\(.Containers.Name),\(.Containers.HasResources),\(.Containers.CPU_Request),\(.Containers.CPU_Limit),\(.Containers.Memory_Request),\(.Containers.Memory_Limit)"' > "$summary_file"

# 初始化汇总变量
cpu_request_sum=0
cpu_limit_sum=0
memory_request_sum=0
memory_limit_sum=0
cpu_usage_sum=0
memory_usage_sum=0
total_pods=0
pods_without_resources=0
pvc_request_sum=0

# 获取实际资源使用情况
if [[ "$OUTPUT_FORMAT" != "summary" ]]; then
  echo "Fetching actual resource usage in namespace: $NAMESPACE"
fi
kubectl top pod -n "$NAMESPACE" > "$top_file"

# 检查是否成功获取资源使用情况
if [[ $? -ne 0 ]]; then
  if [[ "$OUTPUT_FORMAT" != "summary" ]]; then
    echo "Warning: Failed to get actual resource usage in namespace $NAMESPACE"
  fi
  has_top_data=false
else
  has_top_data=true
  # 创建临时文件用于存储处理后的资源使用数据
  usage_data_file=$(mktemp)
  
  # 处理top数据，跳过表头行
  tail -n +2 "$top_file" | while read -r line; do
    pod_name=$(echo "$line" | awk '{print $1}')
    cpu_usage=$(echo "$line" | awk '{print $2}')
    memory_usage=$(echo "$line" | awk '{print $3}')
    
    # 转换CPU使用量为毫核(m)
    if [[ "$cpu_usage" =~ m$ ]]; then
      cpu_usage_value=${cpu_usage%m}
    else
      cpu_usage_value=$(echo "$cpu_usage * 1000" | bc)
    fi
    
    # 转换内存使用量为MiB
    if [[ "$memory_usage" =~ Ki$ ]]; then
      memory_usage_value=$(echo "${memory_usage%Ki} / 1024" | bc)
    elif [[ "$memory_usage" =~ Mi$ ]]; then
      memory_usage_value=${memory_usage%Mi}
    elif [[ "$memory_usage" =~ Gi$ ]]; then
      memory_usage_value=$(echo "${memory_usage%Gi} * 1024" | bc)
    elif [[ "$memory_usage" =~ Ti$ ]]; then
      memory_usage_value=$(echo "${memory_usage%Ti} * 1024 * 1024" | bc)
    else
      # 假设为字节
      memory_usage_value=$(echo "$memory_usage / 1024 / 1024" | bc)
    fi
    
    # 将处理后的数据写入临时文件
    echo "$pod_name,$cpu_usage,$memory_usage,$cpu_usage_value,$memory_usage_value" >> "$usage_data_file"
  done
  
  # 声明关联数组用于存储Pod的资源使用情况
  declare -A pod_cpu_usage
  declare -A pod_memory_usage
  
  # 从临时文件中读取数据并累加总量
  while IFS=, read -r pod_name cpu_usage memory_usage cpu_usage_value memory_usage_value; do
    # 存储到关联数组中
    pod_cpu_usage[$pod_name]=$cpu_usage
    pod_memory_usage[$pod_name]=$memory_usage
    
    # 累加总量
    cpu_usage_sum=$(echo "$cpu_usage_sum + $cpu_usage_value" | bc)
    memory_usage_sum=$(echo "$memory_usage_sum + $memory_usage_value" | bc)
  done < "$usage_data_file"
  
  # 删除临时文件
  rm -f "$usage_data_file"
fi

# 打印表头
if [[ "$OUTPUT_FORMAT" == "csv" ]]; then
  if [[ "$has_top_data" == "true" ]]; then
    echo "Pod名称,状态,容器名称,是否设置资源,CPU请求,CPU限制,内存请求,内存限制,CPU使用量,内存使用量" > pod_resources_"$NAMESPACE".csv
  else
    echo "Pod名称,状态,容器名称,是否设置资源,CPU请求,CPU限制,内存请求,内存限制" > pod_resources_"$NAMESPACE".csv
  fi
fi

# 为控制台输出添加表头
if [[ "$OUTPUT_FORMAT" == "console" ]]; then
  echo ""
  if [[ "$has_top_data" == "true" ]]; then
    printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s %-15s %-15s\n" \
      "Pod名称" "状态" "容器名称" "资源设置" "CPU请求" "CPU限制" "内存请求" "内存限制" "CPU使用量" "内存使用量"
    printf "%s\n" "$(printf '=%.0s' {1..180})"
  else
    printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s\n" \
      "Pod名称" "状态" "容器名称" "资源设置" "CPU请求" "CPU限制" "内存请求" "内存限制"
    printf "%s\n" "$(printf '=%.0s' {1..140})"
  fi
fi

# 处理每个Pod的资源信息
while IFS=, read -r pod_name status container_name has_resources cpu_req cpu_lim mem_req mem_lim; do
  total_pods=$((total_pods + 1))
  
  # 检查是否设置了资源
  if [[ "$has_resources" == "false" ]]; then
    pods_without_resources=$((pods_without_resources + 1))
    
    # 获取实际使用量数据（如果有）
    cpu_usage="未获取"
    memory_usage="未获取"
    if [[ "$has_top_data" == "true" ]]; then
      # 从top命令输出中查找该Pod的使用量
      pod_usage=$(grep "^$pod_name " "$top_file")
      if [[ -n "$pod_usage" ]]; then
        cpu_usage=$(echo "$pod_usage" | awk '{print $2}')
        memory_usage=$(echo "$pod_usage" | awk '{print $3}')
      fi
    fi
    
    # 输出没有设置资源的Pod信息
    if [[ "$OUTPUT_FORMAT" == "console" ]]; then
      if [[ "$has_top_data" == "true" ]]; then
        printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s %-15s %-15s\n" \
          "$pod_name" "$status" "$container_name" "未设置资源" "$cpu_req" "$cpu_lim" "$mem_req" "$mem_lim" "$cpu_usage" "$memory_usage"
      else
        printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s\n" \
          "$pod_name" "$status" "$container_name" "未设置资源" "$cpu_req" "$cpu_lim" "$mem_req" "$mem_lim"
      fi
    elif [[ "$OUTPUT_FORMAT" == "csv" ]]; then
      if [[ "$has_top_data" == "true" ]]; then
        echo "$pod_name,$status,$container_name,否,$cpu_req,$cpu_lim,$mem_req,$mem_lim,$cpu_usage,$memory_usage" >> pod_resources_"$NAMESPACE".csv
      else
        echo "$pod_name,$status,$container_name,否,$cpu_req,$cpu_lim,$mem_req,$mem_lim" >> pod_resources_"$NAMESPACE".csv
      fi
    fi
    
    # 不计入总和
    continue
  fi
  
  # 转换CPU资源为毫核(m)
  if [[ "$cpu_req" != "未设置" ]]; then
    if [[ "$cpu_req" =~ m$ ]]; then
      cpu_req_value=${cpu_req%m}
    else
      cpu_req_value=$(echo "$cpu_req * 1000" | bc)
    fi
    cpu_request_sum=$(echo "$cpu_request_sum + $cpu_req_value" | bc)
  fi
  
  if [[ "$cpu_lim" != "未设置" ]]; then
    if [[ "$cpu_lim" =~ m$ ]]; then
      cpu_lim_value=${cpu_lim%m}
    else
      cpu_lim_value=$(echo "$cpu_lim * 1000" | bc)
    fi
    cpu_limit_sum=$(echo "$cpu_limit_sum + $cpu_lim_value" | bc)
  fi
  
  # 转换内存资源为MiB
  if [[ "$mem_req" != "未设置" ]]; then
    if [[ "$mem_req" =~ Ki$ ]]; then
      mem_req_value=$(echo "${mem_req%Ki} / 1024" | bc)
    elif [[ "$mem_req" =~ Mi$ ]]; then
      mem_req_value=${mem_req%Mi}
    elif [[ "$mem_req" =~ Gi$ ]]; then
      mem_req_value=$(echo "${mem_req%Gi} * 1024" | bc)
    elif [[ "$mem_req" =~ Ti$ ]]; then
      mem_req_value=$(echo "${mem_req%Ti} * 1024 * 1024" | bc)
    else
      # 假设为字节
      mem_req_value=$(echo "$mem_req / 1024 / 1024" | bc)
    fi
    memory_request_sum=$(echo "$memory_request_sum + $mem_req_value" | bc)
  fi
  
  if [[ "$mem_lim" != "未设置" ]]; then
    if [[ "$mem_lim" =~ Ki$ ]]; then
      mem_lim_value=$(echo "${mem_lim%Ki} / 1024" | bc)
    elif [[ "$mem_lim" =~ Mi$ ]]; then
      mem_lim_value=${mem_lim%Mi}
    elif [[ "$mem_lim" =~ Gi$ ]]; then
      mem_lim_value=$(echo "${mem_lim%Gi} * 1024" | bc)
    elif [[ "$mem_lim" =~ Ti$ ]]; then
      mem_lim_value=$(echo "${mem_lim%Ti} * 1024 * 1024" | bc)
    else
      # 假设为字节
      mem_lim_value=$(echo "$mem_lim / 1024 / 1024" | bc)
    fi
    memory_limit_sum=$(echo "$memory_limit_sum + $mem_lim_value" | bc)
  fi
  
  # 获取实际使用量数据（如果有）
  cpu_usage="未获取"
  memory_usage="未获取"
  if [[ "$has_top_data" == "true" ]]; then
    # 从top命令输出中查找该Pod的使用量
    pod_usage=$(grep "^$pod_name " "$top_file")
    if [[ -n "$pod_usage" ]]; then
      cpu_usage=$(echo "$pod_usage" | awk '{print $2}')
      memory_usage=$(echo "$pod_usage" | awk '{print $3}')
    fi
  fi
  
  # 输出有资源设置的Pod信息
  if [[ "$OUTPUT_FORMAT" == "console" ]]; then
    if [[ "$has_top_data" == "true" ]]; then
      printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s %-15s %-15s\n" \
        "$pod_name" "$status" "$container_name" "已设置资源" "$cpu_req" "$cpu_lim" "$mem_req" "$mem_lim" "$cpu_usage" "$memory_usage"
    else
      printf "%-40s %-10s %-20s %-15s %-15s %-15s %-15s %-15s\n" \
        "$pod_name" "$status" "$container_name" "已设置资源" "$cpu_req" "$cpu_lim" "$mem_req" "$mem_lim"
    fi
  elif [[ "$OUTPUT_FORMAT" == "csv" ]]; then
    if [[ "$has_top_data" == "true" ]]; then
      echo "$pod_name,$status,$container_name,是,$cpu_req,$cpu_lim,$mem_req,$mem_lim,$cpu_usage,$memory_usage" >> pod_resources_"$NAMESPACE".csv
    else
      echo "$pod_name,$status,$container_name,是,$cpu_req,$cpu_lim,$mem_req,$mem_lim" >> pod_resources_"$NAMESPACE".csv
    fi
  fi
  
done < "$summary_file"

# 输出汇总信息
pvc_request_sum=0
if kubectl get pvc -n "$NAMESPACE" -o json > /dev/null 2>&1; then
  while read -r storage; do
    if [[ -z "$storage" ]]; then
      continue
    fi
    if [[ "$storage" =~ Ki$ ]]; then
      v=$(echo "${storage%Ki} / 1024 / 1024" | bc)
    elif [[ "$storage" =~ Mi$ ]]; then
      v=$(echo "${storage%Mi} / 1024" | bc)
    elif [[ "$storage" =~ Gi$ ]]; then
      v=${storage%Gi}
    elif [[ "$storage" =~ Ti$ ]]; then
      v=$(echo "${storage%Ti} * 1024" | bc)
    elif [[ "$storage" =~ Pi$ ]]; then
      v=$(echo "${storage%Pi} * 1024 * 1024" | bc)
    else
      v=$(echo "$storage / 1024 / 1024 / 1024" | bc)
    fi
    pvc_request_sum=$(echo "$pvc_request_sum + $v" | bc)
  done < <(kubectl get pvc -n "$NAMESPACE" -o json | jq -r '.items[]?.spec.resources.requests.storage // empty')
fi

if [[ "$OUTPUT_FORMAT" == "summary" ]]; then
  echo "${cpu_request_sum},${cpu_limit_sum},${memory_request_sum},${memory_limit_sum},${cpu_usage_sum},${memory_usage_sum},${pvc_request_sum}"
  exit 0
fi

if [[ "$OUTPUT_FORMAT" == "console" ]]; then
  echo ""
  echo "汇总信息:"
  echo "----------------------------------------"
  echo "总Pod数: $total_pods"
  echo "未设置资源的Pod数: $pods_without_resources"
  echo "CPU请求总量: ${cpu_request_sum}m"
  echo "CPU限制总量: ${cpu_limit_sum}m"
  echo "内存请求总量: ${memory_request_sum}Mi"
  echo "内存限制总量: ${memory_limit_sum}Mi"
  echo "PVC声明总量: ${pvc_request_sum}Gi"
  
  if [[ "$has_top_data" == "true" ]]; then
    echo "CPU实际使用总量: ${cpu_usage_sum}m"
    echo "内存实际使用总量: ${memory_usage_sum}Mi"
    
    # 计算使用率
    if [[ $cpu_request_sum -gt 0 ]]; then
      cpu_usage_percent=$(echo "scale=2; $cpu_usage_sum * 100 / $cpu_request_sum" | bc)
      echo "CPU使用率(相对于请求): ${cpu_usage_percent}%"
    fi
    
    if [[ $cpu_limit_sum -gt 0 ]]; then
      cpu_limit_percent=$(echo "scale=2; $cpu_usage_sum * 100 / $cpu_limit_sum" | bc)
      echo "CPU使用率(相对于限制): ${cpu_limit_percent}%"
    fi
    
    if [[ $memory_request_sum -gt 0 ]]; then
      memory_usage_percent=$(echo "scale=2; $memory_usage_sum * 100 / $memory_request_sum" | bc)
      echo "内存使用率(相对于请求): ${memory_usage_percent}%"
    fi
    
    if [[ $memory_limit_sum -gt 0 ]]; then
      memory_limit_percent=$(echo "scale=2; $memory_usage_sum * 100 / $memory_limit_sum" | bc)
      echo "内存使用率(相对于限制): ${memory_limit_percent}%"
    fi
  else
    echo "未能获取实际资源使用情况"
  fi
elif [[ "$OUTPUT_FORMAT" == "csv" ]]; then
  if [[ "$has_top_data" == "true" ]]; then
    csv_columns=10
  else
    csv_columns=8
  fi
  comma_tail_for_kv=""
  comma_tail_for_title=""
  for ((i=0; i<csv_columns-2; i++)); do
    comma_tail_for_kv+=","
  done
  for ((i=0; i<csv_columns-1; i++)); do
    comma_tail_for_title+=","
  done

  echo "" >> pod_resources_"$NAMESPACE".csv
  echo "汇总信息${comma_tail_for_title}" >> pod_resources_"$NAMESPACE".csv
  echo "总Pod数,$total_pods${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "未设置资源的Pod数,$pods_without_resources${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "CPU请求总量,${cpu_request_sum}m${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "CPU限制总量,${cpu_limit_sum}m${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "内存请求总量,${memory_request_sum}Mi${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "内存限制总量,${memory_limit_sum}Mi${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  echo "PVC声明总量,${pvc_request_sum}Gi${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
  
  if [[ "$has_top_data" == "true" ]]; then
    echo "CPU实际使用总量,${cpu_usage_sum}m${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    echo "内存实际使用总量,${memory_usage_sum}Mi${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    
    # 计算使用率
    if [[ $cpu_request_sum -gt 0 ]]; then
      cpu_usage_percent=$(echo "scale=2; $cpu_usage_sum * 100 / $cpu_request_sum" | bc)
      echo "CPU使用率(相对于请求),${cpu_usage_percent}%${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    fi
    
    if [[ $cpu_limit_sum -gt 0 ]]; then
      cpu_limit_percent=$(echo "scale=2; $cpu_usage_sum * 100 / $cpu_limit_sum" | bc)
      echo "CPU使用率(相对于限制),${cpu_limit_percent}%${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    fi
    
    if [[ $memory_request_sum -gt 0 ]]; then
      memory_usage_percent=$(echo "scale=2; $memory_usage_sum * 100 / $memory_request_sum" | bc)
      echo "内存使用率(相对于请求),${memory_usage_percent}%${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    fi
    
    if [[ $memory_limit_sum -gt 0 ]]; then
      memory_limit_percent=$(echo "scale=2; $memory_usage_sum * 100 / $memory_limit_sum" | bc)
      echo "内存使用率(相对于限制),${memory_limit_percent}%${comma_tail_for_kv}" >> pod_resources_"$NAMESPACE".csv
    fi
  else
    echo "未能获取实际资源使用情况${comma_tail_for_title}" >> pod_resources_"$NAMESPACE".csv
  fi
  
  echo "CSV输出已保存到: pod_resources_${NAMESPACE}.csv"
fi
