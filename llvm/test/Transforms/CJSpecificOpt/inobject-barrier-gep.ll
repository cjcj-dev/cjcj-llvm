; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-mark-inobject-gep=false -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s --check-prefix=OFF

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%"ObjLayout.Foo" = type { ptr addrspace(1), ptr addrspace(1) }
%"ObjLayout.Small" = type { ptr addrspace(1) }
%"record.Arr" = type { ptr addrspace(1), i64 }
%ArrayLayout.refArray = type { %ArrayBase, [0 x ptr addrspace(1)] }
%ArrayBase = type { i64 }

; Positive 1: Same-block single-use ObjLayout GEP at offset 8 + 0 gets inbounds in place.
; CHECK-LABEL: define ptr addrspace(1) @objlayout_same_bb(
; CHECK: %slot = getelementptr inbounds %ObjLayout.Foo, ptr addrspace(1) %obj, i64 0, i32 1
; CHECK: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
; OFF-LABEL: define ptr addrspace(1) @objlayout_same_bb(
; OFF: %slot = getelementptr %ObjLayout.Foo, ptr addrspace(1) %obj, i64 0, i32 1
define ptr addrspace(1) @objlayout_same_bb(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr %"ObjLayout.Foo", ptr addrspace(1) %obj, i64 0, i32 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !tbaa !3
  ret ptr addrspace(1) %v
}

; Positive 2: Hoisted GEP in entry is NOT mutated in place (avoiding poison on the null path);
; a local inbounds clone is inserted right before the barrier in the dereferencing block.
; CHECK-LABEL: define ptr addrspace(1) @objlayout_hoisted_clones_locally(
; CHECK: entry:
; CHECK: %slot = getelementptr %ObjLayout.Foo, ptr addrspace(1) %obj, i64 0, i32 1
; CHECK: deref:
; CHECK: [[CLONE:%.*]] = getelementptr inbounds %ObjLayout.Foo, ptr addrspace(1) %obj, i64 0, i32 1
; CHECK: call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) [[CLONE]])
define ptr addrspace(1) @objlayout_hoisted_clones_locally(ptr addrspace(1) %obj, i1 %nonnull) gc "cangjie" {
entry:
  %slot = getelementptr %"ObjLayout.Foo", ptr addrspace(1) %obj, i64 0, i32 1
  br i1 %nonnull, label %deref, label %done
deref:
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !tbaa !3
  ret ptr addrspace(1) %v
done:
  ret ptr addrspace(1) %slot
}

; Positive 3: ArrayLayout header-skip GEP (offset 8) feeding an inbounds element GEP gets inbounds.
; CHECK-LABEL: define ptr addrspace(1) @arraylayout_header_skip(
; CHECK: %payload = getelementptr inbounds ptr, ptr addrspace(1) %arr, i64 1
; CHECK: %elem = getelementptr inbounds %ArrayLayout.refArray, ptr addrspace(1) %payload, i64 0, i32 1, i64 %i
define ptr addrspace(1) @arraylayout_header_skip(ptr addrspace(1) %arr, i64 %i) gc "cangjie" {
entry:
  %payload = getelementptr ptr, ptr addrspace(1) %arr, i64 1
  %elem = getelementptr inbounds %ArrayLayout.refArray, ptr addrspace(1) %payload, i64 0, i32 1, i64 %i
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %arr, ptr addrspace(1) %elem), !tbaa !6
  ret ptr addrspace(1) %v
}

; Positive 4: Embedded record field at header+0 off matching BaseObj gets inbounds.
; CHECK-LABEL: define ptr addrspace(1) @embedded_record_field(
; CHECK: %slot = getelementptr inbounds %record.Arr, ptr addrspace(1) %obj, i64 0, i32 1
define ptr addrspace(1) @embedded_record_field(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr %"record.Arr", ptr addrspace(1) %obj, i64 0, i32 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !tbaa !8
  ret ptr addrspace(1) %v
}

; Negative 1: Mismatched GEP offset vs TBAA offset MUST NOT get inbounds.
; CHECK-LABEL: define ptr addrspace(1) @neg_offset_mismatch(
; CHECK: %slot = getelementptr %ObjLayout.Foo, ptr addrspace(1) %obj, i64 1, i32 0
define ptr addrspace(1) @neg_offset_mismatch(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr %"ObjLayout.Foo", ptr addrspace(1) %obj, i64 1, i32 0
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !tbaa !3
  ret ptr addrspace(1) %v
}

; Negative 2: Out-of-bounds TBAA offset (>= sizeof(ObjLayout.Small) == 8) MUST NOT get inbounds.
; CHECK-LABEL: define ptr addrspace(1) @neg_tbaa_oob(
; CHECK: %slot = getelementptr %ObjLayout.Small, ptr addrspace(1) %obj, i64 3, i32 0
define ptr addrspace(1) @neg_tbaa_oob(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %slot = getelementptr %"ObjLayout.Small", ptr addrspace(1) %obj, i64 3, i32 0
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot), !tbaa !9
  ret ptr addrspace(1) %v
}

; Negative 3: Stack alloca base MUST NOT get inbounds.
; CHECK-LABEL: define ptr addrspace(1) @neg_alloca_base(
; CHECK: %slot = getelementptr ptr, ptr addrspace(1) %p, i64 1
define ptr addrspace(1) @neg_alloca_base() gc "cangjie" {
entry:
  %a = alloca [24 x i8], align 8
  %p = addrspacecast ptr %a to ptr addrspace(1)
  %slot = getelementptr ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot), !tbaa !3
  ret ptr addrspace(1) %v
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

!0 = !{!"Simple Cangjie TBAA"}
!1 = !{!"omnipotent char", !0, i64 0}
!2 = !{!"pointer", !1, i64 0}
!4 = !{!"ObjLayout.Foo", !2, i64 0, !2, i64 8}
!3 = !{!4, !2, i64 0}
!5 = !{!"ArrayLayout.refArray", !1, i64 0, !2, i64 8}
!6 = !{!5, !2, i64 8}
!7 = !{!"record.Arr", !2, i64 0, !1, i64 8}
!8 = !{!7, !2, i64 0}
!10 = !{!"ObjLayout.Small", !2, i64 0, !2, i64 16}
!9 = !{!10, !2, i64 16}
