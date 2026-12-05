; RUN: opt --opaque-pointers -passes=cj-specific-opt -verify-each -S %s | FileCheck %s

declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @llvm.memset.p1.i64(ptr addrspace(1), i8, i64, i1 immarg)
declare void @llvm.memmove.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1 immarg)
declare ptr @CJ_MCC_GetMTable(ptr, ptr) #0
declare ptr @CJ_MCC_GetMethodOuterTI(ptr, ptr, i64) #0
attributes #0 = { readnone speculatable willreturn "cj-runtime" "gc-leaf-function" }

; CHECK-LABEL: define void @clear(
; CHECK-NOT: alloca
; CHECK-NOT: addrspacecast
; CHECK: call void @llvm.memset.p0.i64(ptr {{.*}}%p, i8 0, i64 8, i1 false)
; CHECK: ret void
define void @clear(ptr %p) gc "cangjie" {
  %dead = alloca i64
  call void @llvm.cj.memset.p0(ptr %dead, i8 0, i64 8, i1 false)
  %managed = addrspacecast ptr %p to ptr addrspace(1)
  call void @llvm.memset.p1.i64(ptr addrspace(1) %managed, i8 0, i64 8, i1 false)
  ret void
}

; CHECK-LABEL: define void @overlap(
; CHECK-NOT: addrspacecast
; CHECK: call void @llvm.memmove.p0.p0.i64(ptr align 8 %p, ptr align 4 %p, i64 8, i1 true)
define void @overlap(ptr %p) gc "cangjie" {
  %managed = addrspacecast ptr %p to ptr addrspace(1)
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 8 %managed, ptr addrspace(1) align 4 %managed, i64 8, i1 true)
  ret void
}

; CHECK-LABEL: define ptr @dispatch(
; CHECK: [[TABLE:%.*]] = call ptr @CJ_MCC_GetMTableAndOuterTI(ptr %ti, ptr %iface, i64 2, ptr %mtable.outer.ti)
; CHECK: getelementptr ptr, ptr [[TABLE]], i64 2
; CHECK: load ptr, ptr %mtable.outer.ti
define ptr @dispatch(ptr noundef %ti, ptr noundef %iface) gc "cangjie" {
  %table = call ptr @CJ_MCC_GetMTable(ptr %ti, ptr %iface)
  %entry = getelementptr ptr, ptr %table, i64 2
  %method = load ptr, ptr %entry
  %outer = call ptr @CJ_MCC_GetMethodOuterTI(ptr %ti, ptr %iface, i64 2)
  %res = call ptr %method(ptr %outer)
  ret ptr %res
}
