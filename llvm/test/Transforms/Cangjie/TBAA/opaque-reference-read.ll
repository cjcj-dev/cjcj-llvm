; RUN: opt -opaque-pointers -passes=insert-cj-tbaa -verify-each -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"
%Record = type { i64, ptr addrspace(1) }

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

; CHECK-LABEL: define ptr addrspace(1) @read(
; CHECK: %ref = call ptr addrspace(1) @llvm.cj.gcread.ref({{.*}}), !tbaa ![[TAG:[0-9]+]]
define ptr addrspace(1) @read(ptr addrspace(1) %owner) {
  %field = getelementptr %Record, ptr addrspace(1) %owner, i32 0, i32 1
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %owner, ptr addrspace(1) %field)
  ret ptr addrspace(1) %ref
}

; CHECK-LABEL: define ptr addrspace(1) @unknown(
; CHECK: %ref = load ptr addrspace(1), ptr %p, align {{[0-9]+}}{{$}}
define ptr addrspace(1) @unknown(ptr %p) {
  %ref = load ptr addrspace(1), ptr %p
  ret ptr addrspace(1) %ref
}

; CHECK: ![[TAG]] = !{![[REC:[0-9]+]], ![[PTR:[0-9]+]], i64 8}
; CHECK: ![[REC]] = !{!"Record", {{.*}}, ![[PTR]], i64 8}
; CHECK: ![[PTR]] = !{!"pointer",
