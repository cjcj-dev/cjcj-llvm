; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -passes='loop-vectorize,instcombine' -force-vector-width=4 -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=loop-vectorize -force-vector-width=4 -force-vector-interleave=1 -S %s | FileCheck %s --check-prefix=SINGLE

target triple = "x86_64-unknown-linux-gnu"

; Reserve the last scalar check and round down to full pairs of vectors.
; CHECK-LABEL: @fill(
; CHECK: vector.ph:
; CHECK: [[LIMIT:%.*]] = and i32 {{.*}}, {{120|-8}}
; CHECK: vector.body:
; CHECK-COUNT-2: store <4 x i32>
; CHECK: [[NEXT:%.*]] = add nuw {{.*}}i32 %index, 8
; CHECK: icmp {{uge|ult}} i32 [[NEXT]], [[LIMIT]]
; CHECK: icmp {{ugt|ult}} i64
; CHECK: store i32 %v
; SINGLE-LABEL: @fill(
; SINGLE: vector.body:
; SINGLE: store <4 x i32>
; SINGLE-NOT: store <4 x i32>
; SINGLE: add nuw i32 %index, 4
define void @fill(ptr addrspace(1) %data, i64 %length, i32 %v) gc "cangjie" {
entry:
  br label %check
check:
  %i = phi i32 [ 1, %entry ], [ %next, %body ]
  %wide = sext i32 %i to i64
  %ok = icmp ugt i64 %length, %wide
  br i1 %ok, label %body, label %fail
body:
  %p = getelementptr inbounds i32, ptr addrspace(1) %data, i64 %wide
  store i32 %v, ptr addrspace(1) %p
  %next = add nuw i32 %i, 1
  %stop = icmp eq i32 %next, 128
  br i1 %stop, label %exit, label %check
exit:
  ret void
fail:
  call void @raise(i64 %wide)
  unreachable
}

declare void @raise(i64)
