; REQUIRES: x86-registered-target
; RUN: opt -opaque-pointers --cangjie-pipeline -mtriple=x86_64 -passes=vector-combine -S %s | FileCheck %s

%WithRef = type { i64, ptr addrspace(1) }
%NoRef = type { i64, i64 }

; CHECK-LABEL: @adjacent_reference(
; CHECK: %value = load i64, ptr %field
; CHECK: insertelement <2 x i64> undef, i64 %value
define <2 x i64> @adjacent_reference(ptr byval(%WithRef) align 16 %p) gc "cangjie" {
  %field = getelementptr inbounds %WithRef, ptr %p, i64 0, i32 0
  %value = load i64, ptr %field, align 16
  %v = insertelement <2 x i64> undef, i64 %value, i32 0
  ret <2 x i64> %v
}

; CHECK-LABEL: @adjacent_integer(
; CHECK: load <2 x i64>, ptr %p
define <2 x i64> @adjacent_integer(ptr byval(%NoRef) align 16 %p) gc "cangjie" {
  %field = getelementptr inbounds %NoRef, ptr %p, i64 0, i32 0
  %value = load i64, ptr %field, align 16
  %v = insertelement <2 x i64> undef, i64 %value, i32 0
  ret <2 x i64> %v
}
