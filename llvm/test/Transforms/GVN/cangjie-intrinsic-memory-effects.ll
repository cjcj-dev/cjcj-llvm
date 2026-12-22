; RUN: opt -passes='default<O2>' -S %s | FileCheck %s
; RUN: opt -passes=verify -S %s | FileCheck %s --check-prefix=ATTR

; Assigning reference fields can update the local root registry.
; ATTR: declare void @llvm.cj.assign.local.generic({{.*}}) #[[ASSIGN:[0-9]+]]
; ATTR: attributes #[[ASSIGN]] = { {{.*}}memory(argmem: readwrite, inaccessiblemem: readwrite)
declare void @llvm.cj.assign.local.generic(ptr addrspace(1), ptr addrspace(1), ptr)

declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare i1 @llvm.cj.is.reference(ptr)
declare i1 @llvm.cj.is.typeinfo.equal(ptr, ptr)
declare { ptr, ptr } @llvm.cj.get.mtable.func.outertype(ptr, ptr, i64)

; Allocating an object can trigger a collection and clear a weak reference.
; CHECK-LABEL: @weakref(
; CHECK: %before = {{.*}}call ptr addrspace(1) @llvm.cj.gcread.weakref(
; CHECK: call ptr addrspace(1) @llvm.cj.malloc.object(
; CHECK: %after = {{.*}}call ptr addrspace(1) @llvm.cj.gcread.weakref(
; CHECK: %same = icmp eq ptr addrspace(1) %before, %after
; CHECK: ret i1 %same
define i1 @weakref(ptr addrspace(1) %obj, ptr addrspace(1) %slot, ptr %ti) gc "cangjie" {
  %before = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  %o = call ptr addrspace(1) @llvm.cj.malloc.object(ptr %ti, i32 8)
  %after = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  %same = icmp eq ptr addrspace(1) %before, %after
  ret i1 %same
}

; CHECK-LABEL: @is_reference(
; CHECK: icmp {{eq|ne}} ptr %ti, null
; CHECK-NEXT: br i1
; CHECK: check:
; CHECK: call i1 @llvm.cj.is.reference(
define i1 @is_reference(ptr %ti) {
entry:
  %valid = icmp ne ptr %ti, null
  br i1 %valid, label %check, label %exit
check:
  %result = call i1 @llvm.cj.is.reference(ptr %ti)
  br label %exit
exit:
  %value = phi i1 [ false, %entry ], [ %result, %check ]
  ret i1 %value
}

; CHECK-LABEL: @is_equal(
; CHECK: icmp {{eq|ne}} ptr %ti, null
; CHECK-NEXT: br i1
; CHECK: check:
; CHECK: call i1 @llvm.cj.is.typeinfo.equal(
define i1 @is_equal(ptr %ti, ptr %other) {
entry:
  %valid = icmp ne ptr %ti, null
  br i1 %valid, label %check, label %exit
check:
  %result = call i1 @llvm.cj.is.typeinfo.equal(ptr %ti, ptr %other)
  br label %exit
exit:
  %value = phi i1 [ false, %entry ], [ %result, %check ]
  ret i1 %value
}

; CJ_MCC_GetMTableAndOuterTI writes through an extra pointer. Model its
; out-slot with a pointer operand here to check the intrinsic's own effects
; without depending on the runtime lowering plugin.
; CHECK-LABEL: @outer_type(
; CHECK: call { ptr, ptr } @llvm.cj.get.mtable.func.outertype(
; CHECK: %outer = load ptr, ptr %slot
; CHECK: ret ptr %outer
define ptr @outer_type(ptr %ti) {
  %slot = alloca ptr
  %pair = call { ptr, ptr } @llvm.cj.get.mtable.func.outertype(ptr %ti, ptr %slot, i64 0)
  %outer = load ptr, ptr %slot
  ret ptr %outer
}
