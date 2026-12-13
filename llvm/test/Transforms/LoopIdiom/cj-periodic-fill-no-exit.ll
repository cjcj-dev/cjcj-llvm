; RUN: opt -passes='loop(loop-idiom)' -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "x86_64-unknown-linux-gnu"

define void @no_exit(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define void @no_exit(
; CHECK: store float %value, ptr addrspace(1) %p
; CHECK: %done = icmp eq i64 %next, 403
; CHECK-NEXT: br i1 %done, label %[[BACKEDGE:[^,]+]], label %[[BACKEDGE]]
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ], [ %next, %loop ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 2
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to float
  %p = getelementptr inbounds float, ptr addrspace(1) %a, i64 %i
  store float %value, ptr addrspace(1) %p
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 403
  br i1 %done, label %loop, label %loop
}
