; RUN: opt -opaque-pointers -passes=cj-rewrite-statepoint -verify-each -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"
%NoRef = type { i64 }
%Outer = type { i64, %NoRef, ptr addrspace(1) }
declare void @opaque_call(ptr nocapture)
declare void @poll()
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

; CHECK-LABEL: @across_field(
; CHECK: @llvm.cj.gc.statepoint({{.*}}@poll, {{.*}}"struct-live"(ptr %outer)
define void @across_field(ptr %dst, ptr addrspace(1) %ref) gc "cangjie" {
  %outer = alloca %Outer
  %root = getelementptr inbounds %Outer, ptr %outer, i64 0, i32 2
  store ptr addrspace(1) %ref, ptr %root
  %p = getelementptr inbounds %Outer, ptr %outer, i64 0, i32 1
  call void @opaque_call(ptr %p)
  call void @poll()
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %p, i64 16, i1 false)
  ret void
}

; CHECK-LABEL: @whole_object(
; CHECK: @llvm.cj.gc.statepoint({{.*}}@poll, {{.*}}"struct-live"(ptr %outer)
define void @whole_object(ptr %dst, ptr addrspace(1) %ref) gc "cangjie" {
  %outer = alloca %Outer
  %root = getelementptr inbounds %Outer, ptr %outer, i64 0, i32 2
  store ptr addrspace(1) %ref, ptr %root
  call void @poll()
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %outer, i64 24, i1 false)
  ret void
}
