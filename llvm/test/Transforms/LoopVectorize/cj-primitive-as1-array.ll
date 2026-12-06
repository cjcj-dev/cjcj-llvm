; RUN: opt -passes=loop-vectorize -force-vector-width=4 -force-vector-interleave=1 -S < %s | FileCheck %s
;
; Cangjie primitive arrays live in addrspace(1). A scalar element GEP that only
; feeds contiguous primitive loads/stores is widened from one scalar lane-0
; address, so the loop may vectorize. Reference arrays, gathers and strided
; accesses must stay scalar: no <N x ptr addrspace(1)> may ever be created.

; Positive: contiguous Int64 sum reduction.
; CHECK-LABEL: @sum_i64(
; CHECK: vector.body:
; CHECK: getelementptr inbounds i64, ptr addrspace(1) %a, i64
; CHECK: load <4 x i64>, ptr addrspace(1)
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret i64
define i64 @sum_i64(ptr addrspace(1) %a, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i64 [ 0, %entry ], [ %s.next, %loop ]
  %p = getelementptr inbounds i64, ptr addrspace(1) %a, i64 %i
  %v = load i64, ptr addrspace(1) %p, align 8
  %s.next = add i64 %s, %v
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret i64 %s.next
}

; Positive: c[i] = a[i] + b[i] on the Cangjie ArrayLayout shape of Float64.
; CHECK-LABEL: @add_f64(
; CHECK: vector.body:
; CHECK: load <4 x double>, ptr addrspace(1)
; CHECK: load <4 x double>, ptr addrspace(1)
; CHECK: fadd <4 x double>
; CHECK: store <4 x double> {{.*}}, ptr addrspace(1)
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret void
define void @add_f64(ptr addrspace(1) noalias %c, ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %b, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %pa = getelementptr inbounds { i64, [0 x double] }, ptr addrspace(1) %a, i64 0, i32 1, i64 %i
  %pb = getelementptr inbounds { i64, [0 x double] }, ptr addrspace(1) %b, i64 0, i32 1, i64 %i
  %pc = getelementptr inbounds { i64, [0 x double] }, ptr addrspace(1) %c, i64 0, i32 1, i64 %i
  %va = load double, ptr addrspace(1) %pa, align 8
  %vb = load double, ptr addrspace(1) %pb, align 8
  %sum = fadd double %va, %vb
  store double %sum, ptr addrspace(1) %pc, align 8
  %i.next = add nuw nsw i64 %i, 1
  %cmp = icmp eq i64 %i.next, %n
  br i1 %cmp, label %exit, label %loop

exit:
  ret void
}

; Negative: object-reference array copy (loaded/stored values are GC refs).
; CHECK-LABEL: @copy_refs(
; CHECK-NOT: vector.body:
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret void
define void @copy_refs(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %ps = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %r = load ptr addrspace(1), ptr addrspace(1) %ps, align 8
  %pd = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  store ptr addrspace(1) %r, ptr addrspace(1) %pd, align 8
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret void
}

; Negative: indexed gather a[idx[i]] on addrspace(1).
; CHECK-LABEL: @gather_sum(
; CHECK-NOT: vector.body:
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret i64
define i64 @gather_sum(ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %idx, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i64 [ 0, %entry ], [ %s.next, %loop ]
  %pi = getelementptr inbounds i64, ptr addrspace(1) %idx, i64 %i
  %k = load i64, ptr addrspace(1) %pi, align 8
  %p = getelementptr inbounds i64, ptr addrspace(1) %a, i64 %k
  %v = load i64, ptr addrspace(1) %p, align 8
  %s.next = add i64 %s, %v
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret i64 %s.next
}

; Negative: stride-2 access is not unit-stride contiguous.
; CHECK-LABEL: @strided_sum(
; CHECK-NOT: vector.body:
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret i64
define i64 @strided_sum(ptr addrspace(1) %a, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i64 [ 0, %entry ], [ %s.next, %loop ]
  %j = shl nuw nsw i64 %i, 1
  %p = getelementptr inbounds i64, ptr addrspace(1) %a, i64 %j
  %v = load i64, ptr addrspace(1) %p, align 8
  %s.next = add i64 %s, %v
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret i64 %s.next
}

; Negative: the element address escapes the loop (LCSSA user).
; CHECK-LABEL: @escaping_addr(
; CHECK-NOT: vector.body:
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @escaping_addr(ptr addrspace(1) %a, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %p = getelementptr inbounds i64, ptr addrspace(1) %a, i64 %i
  store i64 0, ptr addrspace(1) %p, align 8
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret ptr addrspace(1) %p
}
