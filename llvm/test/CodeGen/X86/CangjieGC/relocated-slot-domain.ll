; REQUIRES: x86-registered-target
; RUN: llc --cangjie-pipeline -mtriple=x86_64 -verify-machineinstrs -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s

; The reservation decision survives relocation. The slot value and the
; thread's load-bad mask must both be read again after the safepoint.
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare token @llvm.cj.gc.statepoint(...)
declare i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token, i32 immarg, i32 immarg)
declare void @safepoint()

; CHECK-LABEL: define i8 addrspace(1)* @same_object(
; CHECK: cj.read.inheap.first.start = load
; CHECK: !cj.colored.value
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %moved = call {{.*}}@llvm.cj.gc.relocate
; CHECK-NOT: @g_cjHeapRange
; CHECK: br i1 %cj.inheap.known
; CHECK: !cj.colored.value
; CHECK: cj.loadbadmask{{[0-9]*}} = load
; CHECK: ret i8 addrspace(1)*
define i8 addrspace(1)* @same_object(i8 addrspace(1)* %obj, i1* %seen) gc "cangjie" {
  %p = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %slot = bitcast i8 addrspace(1)* %p to i8 addrspace(1)* addrspace(1)*
  %first = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot)
  %isnull = icmp eq i8 addrspace(1)* %first, null
  store i1 %isnull, i1* %seen
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, void ()* @safepoint, i32 0, i32 0) [ "gc-live"(i8 addrspace(1)* %obj) ]
  %moved = call i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %sp, i32 0, i32 0)
  %q = getelementptr inbounds i8, i8 addrspace(1)* %moved, i64 8
  %again = bitcast i8 addrspace(1)* %q to i8 addrspace(1)* addrspace(1)*
  %second = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %moved, i8 addrspace(1)* addrspace(1)* %again)
  ret i8 addrspace(1)* %second
}

; CHECK-LABEL: define i8 addrspace(1)* @other_object(
; CHECK: cj.read.inheap.first.start = load
; CHECK: !cj.colored.value
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %moved = call {{.*}}@llvm.cj.gc.relocate
; CHECK: cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: !cj.colored.value
; CHECK: cj.loadbadmask{{[0-9]*}} = load
; CHECK: ret i8 addrspace(1)*
define i8 addrspace(1)* @other_object(i8 addrspace(1)* %obj, i8 addrspace(1)* %other, i1* %seen) gc "cangjie" {
  %p = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %slot = bitcast i8 addrspace(1)* %p to i8 addrspace(1)* addrspace(1)*
  %first = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot)
  %isnull = icmp eq i8 addrspace(1)* %first, null
  store i1 %isnull, i1* %seen
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, void ()* @safepoint, i32 0, i32 0) [ "gc-live"(i8 addrspace(1)* %other) ]
  %moved = call i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %sp, i32 0, i32 0)
  %q = getelementptr inbounds i8, i8 addrspace(1)* %moved, i64 16
  %again = bitcast i8 addrspace(1)* %q to i8 addrspace(1)* addrspace(1)*
  %second = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %moved, i8 addrspace(1)* addrspace(1)* %again)
  ret i8 addrspace(1)* %second
}

; A derived pointer may have a runtime displacement outside the known field.
; CHECK-LABEL: define i8 addrspace(1)* @interior_slot(
; CHECK: cj.read.inheap.first.start = load
; CHECK: !cj.colored.value
; CHECK: @llvm.cj.gc.statepoint
; CHECK: %moved = call {{.*}}@llvm.cj.gc.relocate
; CHECK: cj.read.inheap.first.start{{[0-9]+}} = load
; CHECK: !cj.colored.value
; CHECK: cj.loadbadmask{{[0-9]*}} = load
; CHECK: ret i8 addrspace(1)*
define i8 addrspace(1)* @interior_slot(i8 addrspace(1)* %obj, i64 %offset, i1* %seen) gc "cangjie" {
  %p = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  %slot = bitcast i8 addrspace(1)* %p to i8 addrspace(1)* addrspace(1)*
  %first = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %slot)
  %isnull = icmp eq i8 addrspace(1)* %first, null
  store i1 %isnull, i1* %seen
  %interior = getelementptr i8, i8 addrspace(1)* %obj, i64 %offset
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, void ()* @safepoint, i32 0, i32 0) [ "gc-live"(i8 addrspace(1)* %obj, i8 addrspace(1)* %interior) ]
  %moved = call i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %sp, i32 0, i32 1)
  %owner = call i8 addrspace(1)* @llvm.cj.gc.relocate.p1i8(token %sp, i32 0, i32 0)
  %again = bitcast i8 addrspace(1)* %moved to i8 addrspace(1)* addrspace(1)*
  %second = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %owner, i8 addrspace(1)* addrspace(1)* %again)
  ret i8 addrspace(1)* %second
}
