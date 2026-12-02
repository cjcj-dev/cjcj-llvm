; RUN: llc -mtriple=x86_64-unknown-linux-gnu --cangjie-pipeline -O2 -stop-after=stack-coloring %s -o - | FileCheck %s

%struct.String = type { i8 addrspace(1)*, i32, i32 }
%struct.TyId = type { i32 }
%struct.PtrBox = type { i8*, i64 }
%struct.Pod16 = type { i64, i64 }

declare void @llvm.lifetime.start.p0i8(i64 immarg, i8* nocapture)
declare void @llvm.lifetime.end.p0i8(i64 immarg, i8* nocapture)
declare void @llvm.memset.p0i8.i64(i8* nocapture writeonly, i8, i64, i1 immarg)
declare token @llvm.cj.gc.statepoint(...)

declare void @write_tyid(%struct.TyId*)
declare i1 @matches_live()
declare void @make_string(%struct.String*)
declare void @use_ptr_box(%struct.PtrBox*)
declare void @use_pod16(%struct.Pod16*)
declare void @use_bytes(i8*)

; A GC-containing struct alloca initialized in entry and struct-live at a
; statepoint outside its inlined lifetime markers MUST NOT share a stack slot
; with a non-GC alloca whose lifetime precedes the statepoint.
; CHECK-LABEL: name: no_merge_gc_struct_with_non_gc
; CHECK: stack:
; CHECK: - { id: 0, name: gc_str, type: default
; CHECK: - { id: 1, name: non_gc, type: default
; CHECK: LEA64r %stack.1.non_gc
; CHECK: STATEPOINT {{.*}}@matches_live{{.*}}%stack.0.gc_str, 0, 0
define i1 @no_merge_gc_struct_with_non_gc(i1 %cold) gc "cangjie" {
entry:
  %gc_str = alloca %struct.String, align 8
  %non_gc = alloca %struct.TyId, align 8
  %gc_i8 = bitcast %struct.String* %gc_str to i8*
  call void @llvm.memset.p0i8.i64(i8* align 8 %gc_i8, i8 0, i64 16, i1 false)

  %non_gc_i8 = bitcast %struct.TyId* %non_gc to i8*
  call void @llvm.lifetime.start.p0i8(i64 4, i8* nonnull %non_gc_i8)
  %t0 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void (%struct.TyId*)* @write_tyid, i32 1, i32 0, %struct.TyId* nonnull %non_gc) [ "struct-live"(%struct.String* %gc_str) ]
  call void @llvm.lifetime.end.p0i8(i64 4, i8* nonnull %non_gc_i8)

  %t1 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, i1 ()* @matches_live, i32 0, i32 0) [ "struct-live"(%struct.String* %gc_str) ]
  br i1 %cold, label %cold_bb, label %exit

cold_bb:
  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %gc_i8)
  %t2 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void (%struct.String*)* @make_string, i32 1, i32 0, %struct.String* nonnull %gc_str) [ "struct-live"(%struct.String* %gc_str) ]
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %gc_i8)
  br label %exit

exit:
  ret i1 %cold
}

; In Cangjie GC functions, an alloca containing a raw pointer MUST NOT be merged
; with a non-pointer alloca because CJStackPointerInserter inspects
; MFI.getObjectAllocation(FI) after StackColoring.
; CHECK-LABEL: name: no_merge_raw_ptr_alloca_with_pod
; CHECK: stack:
; CHECK: - { id: 0, name: raw_ptr_slot, type: default
; CHECK: - { id: 1, name: pod_slot, type: default
define void @no_merge_raw_ptr_alloca_with_pod() gc "cangjie" {
entry:
  %raw_ptr_slot = alloca %struct.PtrBox, align 8
  %pod_slot = alloca %struct.Pod16, align 8
  %p0 = bitcast %struct.PtrBox* %raw_ptr_slot to i8*
  %p1 = bitcast %struct.Pod16* %pod_slot to i8*

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %p0)
  call void @use_ptr_box(%struct.PtrBox* nonnull %raw_ptr_slot)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %p0)

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %p1)
  call void @use_pod16(%struct.Pod16* nonnull %pod_slot)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %p1)
  ret void
}

; Pure non-pointer allocas used strictly within disjoint lifetimes in a Cangjie
; GC function remain eligible for stack coloring.
; CHECK-LABEL: name: still_merge_disjoint_pod_allocas
; CHECK: stack:
; CHECK: - { id: 0, name: pod_a, type: default
; CHECK-NOT: name: pod_b
define void @still_merge_disjoint_pod_allocas() gc "cangjie" {
entry:
  %pod_a = alloca [16 x i8], align 8
  %pod_b = alloca [16 x i8], align 8
  %a = getelementptr inbounds [16 x i8], [16 x i8]* %pod_a, i64 0, i64 0
  %b = getelementptr inbounds [16 x i8], [16 x i8]* %pod_b, i64 0, i64 0

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %a)
  call void @use_bytes(i8* nonnull %a)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %a)

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %b)
  call void @use_bytes(i8* nonnull %b)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %b)
  ret void
}

; Non-Cangjie functions retain existing StackColoring behavior for pointer
; allocas.
; CHECK-LABEL: name: non_gc_still_merges_disjoint_ptr_allocas
; CHECK: stack:
; CHECK: - { id: 0, name: ptr_a, type: default
; CHECK-NOT: name: ptr_b
define void @non_gc_still_merges_disjoint_ptr_allocas() {
entry:
  %ptr_a = alloca %struct.PtrBox, align 8
  %ptr_b = alloca %struct.PtrBox, align 8
  %a = bitcast %struct.PtrBox* %ptr_a to i8*
  %b = bitcast %struct.PtrBox* %ptr_b to i8*

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %a)
  call void @use_ptr_box(%struct.PtrBox* nonnull %ptr_a)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %a)

  call void @llvm.lifetime.start.p0i8(i64 16, i8* nonnull %b)
  call void @use_ptr_box(%struct.PtrBox* nonnull %ptr_b)
  call void @llvm.lifetime.end.p0i8(i64 16, i8* nonnull %b)
  ret void
}
