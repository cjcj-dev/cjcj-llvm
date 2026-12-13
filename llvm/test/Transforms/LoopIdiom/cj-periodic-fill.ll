; RUN: opt -passes='loop(loop-idiom),verify' -S %s | FileCheck %s
; RUN: sed 's/%%inc, 403/%%inc, 402/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=SHORT
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "x86_64-unknown-linux-gnu"

; The second fill overwrites every element before any read.
define void @overwrite(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define void @overwrite(
; CHECK: first:
; CHECK-NOT: store
; CHECK: second:
; CHECK: store float
; SHORT-LABEL: define void @overwrite(
; SHORT: first:
; SHORT: store <12 x float>
; SHORT: second:
; SHORT: store float
entry:
  br label %first
first:
  %i = phi i64 [ 0, %entry ], [ %next, %first ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 2
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to float
  %p = getelementptr inbounds float, ptr addrspace(1) %a, i64 %i
  store float %value, ptr addrspace(1) %p
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 403
  br i1 %done, label %pre, label %first
pre:
  br label %second
second:
  %j = phi i64 [ 0, %pre ], [ %inc, %second ]
  %x = uitofp i64 %j to float
  %q = getelementptr inbounds float, ptr addrspace(1) %a, i64 %j
  store float %x, ptr addrspace(1) %q
  %inc = add i64 %j, 1
  %last = icmp eq i64 %inc, 403
  br i1 %last, label %exit, label %second
exit:
  ret void
}

define void @periodic(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define {{.*}}@periodic(
; CHECK: store <24 x half> <half 0xH0000, half 0xH4000, half 0xH3C00,
; CHECK: icmp eq i64 %next, 16
; CHECK: exit:
; CHECK: getelementptr inbounds half, ptr addrspace(1) %a, i64 384
; CHECK: store <19 x half>
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 2
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to half
  %p = getelementptr inbounds half, ptr addrspace(1) %a, i64 %i
  store half %value, ptr addrspace(1) %p, align 1
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 403
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define void @wrap(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define {{.*}}@wrap(
; CHECK: store float %value
; CHECK: icmp eq i64 %next, 2000000000
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 5
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to float
  %p = getelementptr inbounds float, ptr addrspace(1) %a, i64 %i
  store float %value, ptr addrspace(1) %p, align 1
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 2000000000
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define void @observable(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define {{.*}}@observable(
; CHECK: store volatile double %value
; CHECK: icmp eq i64 %next, 403
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 2
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to double
  %p = getelementptr inbounds double, ptr addrspace(1) %a, i64 %i
  store volatile double %value, ptr addrspace(1) %p, align 1
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 403
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define half @liveout(ptr addrspace(1) %a) gc "cangjie" {
; CHECK-LABEL: define {{.*}}@liveout(
; CHECK: store half %value
; CHECK: icmp eq i64 %next, 403
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %n = trunc i64 %i to i32
  %product = mul i32 %n, 2
  %rem = urem i32 %product, 3
  %value = uitofp i32 %rem to half
  %p = getelementptr inbounds half, ptr addrspace(1) %a, i64 %i
  store half %value, ptr addrspace(1) %p, align 1
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 403
  br i1 %done, label %exit, label %loop
exit:
  ret half %value
}
