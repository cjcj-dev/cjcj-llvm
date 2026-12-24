; RUN: llc -mtriple=x86_64-unknown-linux-gnu -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -stop-after=cj-barrier-lowering -cj-skip-fast-path-in-cold-blocks=false < %s | FileCheck %s --check-prefix=OFF

; REQUIRES: aarch64-registered-target

; A cold function calls the runtime accessors, like a block that ends in
; unreachable. Other functions keep the inline fast path.

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

; CHECK-LABEL: define ptr addrspace(1) @hot(
; CHECK:         br i1
define ptr addrspace(1) @hot(ptr addrspace(1) %o, ptr addrspace(1) %v) "frame-pointer"="all" gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %r
}

; CHECK-LABEL: define ptr addrspace(1) @cold(
; CHECK-NOT:     br i1
; CHECK:         call {{.*}}@CJ_MCC_ReadRefField
; CHECK-NOT:     br i1
; CHECK:         call {{.*}}@CJ_MCC_WriteRefField_Strong
; CHECK-NOT:     br i1
; CHECK:         ret ptr addrspace(1)
; OFF-LABEL:   define ptr addrspace(1) @cold(
; OFF:           br i1
define ptr addrspace(1) @cold(ptr addrspace(1) %o, ptr addrspace(1) %v) cold "frame-pointer"="all" gc "cangjie" {
  %f = getelementptr i8, ptr addrspace(1) %o, i64 8
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %r
}
