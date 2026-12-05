; RUN: opt -opaque-pointers --cangjie-pipeline -passes=argpromotion -S %s | FileCheck %s

%WithRef = type { i64, ptr addrspace(1) }
%NoRef = type { i64, i64 }

; CHECK-LABEL: define internal ptr addrspace(1) @reference(ptr byval(%WithRef)
define internal ptr addrspace(1) @reference(ptr byval(%WithRef) %arg) {
  %field = getelementptr %WithRef, ptr %arg, i64 0, i32 1
  %ref = load ptr addrspace(1), ptr %field
  ret ptr addrspace(1) %ref
}

; CHECK-LABEL: define internal i64 @integer(i64
define internal i64 @integer(ptr byval(%NoRef) %arg) {
  %field = getelementptr %NoRef, ptr %arg, i64 0, i32 1
  %value = load i64, ptr %field
  ret i64 %value
}

define ptr addrspace(1) @caller(ptr %a, ptr %b, ptr %out) {
  %ref = call ptr addrspace(1) @reference(ptr byval(%WithRef) %a)
  %value = call i64 @integer(ptr byval(%NoRef) %b)
  store i64 %value, ptr %out
  ret ptr addrspace(1) %ref
}
