; RUN: opt --opaque-pointers -passes=cj-barrier-split -S < %s | FileCheck %s
;
; Verify CJBarrierSplit::keepsIntrinsicBaseObj walks Base and Slot recursively
; (P0-1b):
; 1. A PHI merging a heap BaseObj with inttoptr(1) must stay cj.gcread.ref
;    (preserving BaseObj) even at RefPos > 0.
; 2. A record_mut struct write whose ref field sits at RefPos > 0 (non-zero GEP
;    of %this) must stay cj.gcwrite.ref (preserving %bp).

%Pair = type { i64, ptr addrspace(1) }

declare void @llvm.cj.gcread.struct.p0.p1.p1(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.struct.p1.p1.p0(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; CHECK-LABEL: define void @split_phi_inttoptr_base(
; CHECK-NOT: @llvm.cj.gcread.struct
; CHECK: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %base, ptr addrspace(1) %{{.*}})
define void @split_phi_inttoptr_base(i1 %c, ptr addrspace(1) %heap, ptr addrspace(1) %slot, ptr %dst) gc "cangjie" {
entry:
  br i1 %c, label %from_heap, label %from_global

from_heap:
  br label %merge

from_global:
  br label %merge

merge:
  %base = phi ptr addrspace(1) [ %heap, %from_heap ], [ inttoptr (i64 1 to ptr addrspace(1)), %from_global ]
  call void @llvm.cj.gcread.struct.p0.p1.p1(ptr %dst, ptr addrspace(1) %base, ptr addrspace(1) %slot, i64 16), !AggType !0
  ret void
}

; CHECK-LABEL: define void @split_record_mut_nonzero_refpos(
; CHECK-NOT: @llvm.cj.gcwrite.struct
; CHECK: call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %{{.*}}, ptr addrspace(1) %bp, ptr addrspace(1) %{{.*}}, i32 1)
define void @split_record_mut_nonzero_refpos(ptr addrspace(1) %this, ptr addrspace(1) %bp, ptr %src) "record_mut" gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.struct.p1.p1.p0(ptr addrspace(1) %bp, ptr addrspace(1) %this, ptr %src, i64 16), !AggType !0
  ret void
}

!0 = !{%Pair undef}
