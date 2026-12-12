; RUN: opt -passes='cj-rewrite-statepoint<O2>' %s | llc --cangjie-pipeline -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"

; The heap test survives relocation, the field address and color mask do not.
; A non-heap strong read uses the plain root protocol unless the owner is
; tagged as a global struct.
; CHECK-LABEL: define ptr addrspace(1) @fields(
; CHECK: getelementptr inbounds ptr, ptr addrspace(1) %obj, i64 1
; CHECK: @__cj_heap_range_scan_slow
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: ptrtoint ptr addrspace(1) %obj to i64
; CHECK: and i64 {{.*}}, 1
; CHECK: load atomic ptr addrspace(1), ptr addrspace(1) {{.*}} monotonic
; CHECK: @CJ_MCC_ReadRefField
; CHECK: %cj.inheap.known = phi i1
; CHECK: @llvm.cj.gc.statepoint
; CHECK: [[R:%.*]] = call {{.*}}@llvm.cj.gc.relocate
; CHECK: getelementptr inbounds ptr, ptr addrspace(1) [[R]], i64 2
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: br i1 %cj.inheap.known
; CHECK: cj.loadbadmask{{.*}} = load
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @fields(ptr addrspace(1) dereferenceable(24) %obj) gc "cangjie" {
  %a = getelementptr ptr, ptr addrspace(1) %obj, i64 1
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %a)
  call void @consume(ptr addrspace(1) %x)
  %b = getelementptr ptr, ptr addrspace(1) %obj, i64 2
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %b)
  ret ptr addrspace(1) %y
}

; CHECK-LABEL: define ptr addrspace(1) @past_end(
; CHECK: getelementptr ptr, ptr addrspace(1) {{.*}}, i64 3
; CHECK: @__cj_heap_range_scan_slow
; CHECK-NOT: load atomic
; CHECK: @CJ_MCC_ReadRefField
define ptr addrspace(1) @past_end(ptr addrspace(1) dereferenceable(24) %obj) gc "cangjie" {
  call void @consume(ptr addrspace(1) null)
  %b = getelementptr ptr, ptr addrspace(1) %obj, i64 3
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %b)
  ret ptr addrspace(1) %y
}

; The backedge only relocates the argument. Reuse its classification
; for both a read and a store, keeping the full store color protocol.
; CHECK-LABEL: define void @loop_fields(
; CHECK: @__cj_heap_range_scan_slow
; CHECK: %cj.inheap.known = phi i1
; CHECK: loop:
; CHECK: phi ptr addrspace(1)
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: br i1 %cj.inheap.known, label %loadFast
; CHECK: @CJ_MCC_LoadBarrierOnOopFieldPreloaded
; CHECK: br i1 %cj.inheap.known, label %storeFast
; CHECK: cj.storebadmask = load
; CHECK: @CJ_MCC_StoreBarrierOnHeapField
; CHECK: cj.storegoodmask = load
; CHECK: @llvm.cj.gc.statepoint
; CHECK: @llvm.cj.gc.relocate
define void @loop_fields(ptr addrspace(1) dereferenceable(32) %obj, i1 %repeat) gc "cangjie" {
entry:
  %a = getelementptr ptr, ptr addrspace(1) %obj, i64 1
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %a)
  br label %loop
loop:
  %b = getelementptr ptr, ptr addrspace(1) %obj, i64 2
  %y = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %b)
  %c = getelementptr ptr, ptr addrspace(1) %obj, i64 3
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %y, ptr addrspace(1) %obj, ptr addrspace(1) %c, i32 1)
  call void @consume(ptr addrspace(1) %x)
  br i1 %repeat, label %loop, label %exit
exit:
  ret void
}

; A phi with another possible receiver needs a fresh probe. Weak reads
; never get the inline plain-root arm.
; CHECK-LABEL: define ptr addrspace(1) @mixed(
; CHECK: @__cj_heap_range_scan_slow
; CHECK: join:
; CHECK: @__cj_heap_range_scan_slow
; CHECK-NOT: load atomic
; CHECK: @CJ_MCC_LoadBarrierOnWeakOopFieldPreloaded
; CHECK-NOT: load atomic
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @mixed(ptr addrspace(1) %obj, ptr addrspace(1) %other, i1 %cond) gc "cangjie" {
entry:
  %a = getelementptr inbounds ptr, ptr addrspace(1) %obj, i64 1
  %x = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %a)
  br i1 %cond, label %left, label %join
left:
  call void @consume(ptr addrspace(1) %x)
  br label %join
join:
  %p = phi ptr addrspace(1) [ %obj, %left ], [ %other, %entry ]
  %b = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 2
  %y = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %p, ptr addrspace(1) %b)
  ret ptr addrspace(1) %y
}

declare void @consume(ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
