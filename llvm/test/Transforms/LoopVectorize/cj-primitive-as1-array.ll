; RUN: opt -passes=loop-vectorize -force-vector-width=4 -force-vector-interleave=1 -S < %s | FileCheck %s
; RUN: opt -passes='loop-vectorize,loop-mssa(licm)' -force-vector-width=4 -force-vector-interleave=1 -S < %s | FileCheck %s --check-prefix=RTCHK
; RUN: opt -mtriple=x86_64-unknown-linux-gnu -mattr=+avx2 -passes=loop-vectorize -force-vector-width=4 -force-vector-interleave=1 -S < %s | FileCheck %s --check-prefix=MASK
; RUN: sed 's/ gc "cangjie"//g' %s | opt --cangjie-pipeline -passes=loop-vectorize -force-vector-width=4 -force-vector-interleave=1 -S | FileCheck %s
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
define i64 @sum_i64(ptr addrspace(1) %a, i64 %n) gc "cangjie" {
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
define void @add_f64(ptr addrspace(1) noalias %c, ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %b, i64 %n) gc "cangjie" {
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
define void @copy_refs(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, i64 %n) gc "cangjie" {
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
define i64 @gather_sum(ptr addrspace(1) noalias %a, ptr addrspace(1) noalias %idx, i64 %n) gc "cangjie" {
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
define i64 @strided_sum(ptr addrspace(1) %a, i64 %n) gc "cangjie" {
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
define ptr addrspace(1) @escaping_addr(ptr addrspace(1) %a, i64 %n) gc "cangjie" {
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

; Positive: reverse (stride -1) Int64 sum.
; CHECK-LABEL: @reverse_sum(
; CHECK: vector.body:
; CHECK: load <4 x i64>, ptr addrspace(1)
; CHECK: shufflevector <4 x i64>
; CHECK-NOT: x ptr addrspace(1)>
; CHECK: ret i64
define i64 @reverse_sum(ptr addrspace(1) %a, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ %n, %entry ], [ %i.next, %loop ]
  %s = phi i64 [ 0, %entry ], [ %s.next, %loop ]
  %i.next = add nsw i64 %i, -1
  %p = getelementptr inbounds i64, ptr addrspace(1) %a, i64 %i.next
  %v = load i64, ptr addrspace(1) %p, align 8
  %s.next = add i64 %s, %v
  %c = icmp sgt i64 %i.next, 0
  br i1 %c, label %loop, label %exit

exit:
  ret i64 %s.next
}

; Non-noalias AS1 arrays inside an outer loop with a safepoint call. The
; runtime alias check must compare addrspace(1) pointers directly; a diff check
; would emit ptrtoint of GC pointers that LICM can hoist above the call.
; RTCHK-LABEL: @outer_copy(
; RTCHK-NOT: ptrtoint
; RTCHK: icmp ult ptr addrspace(1)
; RTCHK-NOT: ptrtoint
; RTCHK: icmp ult ptr addrspace(1)
; RTCHK-NOT: ptrtoint
; RTCHK: call void @cj_safepoint()
; RTCHK-NOT: ptrtoint
; RTCHK: vector.memcheck:
; RTCHK-NOT: ptrtoint
; RTCHK: vector.body:
; RTCHK-NOT: ptrtoint
; RTCHK: load <4 x i32>, ptr addrspace(1)
; RTCHK-NOT: ptrtoint
; RTCHK: store <4 x i32> {{.*}}, ptr addrspace(1)
; RTCHK-NOT: ptrtoint
; RTCHK: ret void
declare void @cj_safepoint()

define void @outer_copy(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer

outer:
  %j = phi i64 [ 0, %entry ], [ %j.next, %outer.latch ]
  call void @cj_safepoint()
  br label %inner

inner:
  %i = phi i64 [ 0, %outer ], [ %i.next, %inner ]
  %ps = getelementptr inbounds i32, ptr addrspace(1) %src, i64 %i
  %v = load i32, ptr addrspace(1) %ps, align 4
  %w = add i32 %v, 1
  %pd = getelementptr inbounds i32, ptr addrspace(1) %dst, i64 %i
  store i32 %w, ptr addrspace(1) %pd, align 4
  %i.next = add nuw nsw i64 %i, 1
  %ci = icmp eq i64 %i.next, %n
  br i1 %ci, label %outer.latch, label %inner

outer.latch:
  %j.next = add nuw nsw i64 %j, 1
  %cj = icmp eq i64 %j.next, %m
  br i1 %cj, label %exit, label %outer

exit:
  ret void
}

; Predicated store: if (a[i] > 0) b[i] = a[i]. With AVX2 this is a masked
; store through the lane-0 address; never a scatter of <4 x ptr addrspace(1)>.
; MASK-LABEL: @masked_store(
; MASK: vector.body:
; MASK: load <4 x i32>, ptr addrspace(1)
; MASK: call void @llvm.masked.store.v4i32.p1(<4 x i32>
; MASK-NOT: x ptr addrspace(1)>
; MASK-NOT: masked.scatter
; MASK: ret void
define void @masked_store(ptr addrspace(1) noalias %b, ptr addrspace(1) noalias %a, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %pa = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %i
  %v = load i32, ptr addrspace(1) %pa, align 4
  %pos = icmp sgt i32 %v, 0
  br i1 %pos, label %then, label %latch

then:
  %pb = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %i
  store i32 %v, ptr addrspace(1) %pb, align 4
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %c = icmp eq i64 %i.next, %n
  br i1 %c, label %exit, label %loop

exit:
  ret void
}
