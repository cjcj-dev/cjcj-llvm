; RUN: opt -opaque-pointers -passes=cj-rewrite-statepoint -verify-each -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"
%Box = type { ptr addrspace(1) }
declare void @poll()
declare void @consume(ptr)

; Either allocation can be consumed after the poll. Both must be enumerable
; there, even though their addresses and the select all have type ptr.
; CHECK-LABEL: define void @selected(
; CHECK: @llvm.cj.gc.statepoint({{.*}}@poll, {{.*}}"struct-live"(ptr %{{(a, ptr %b|b, ptr %a)}})
define void @selected(i1 %cond, ptr addrspace(1) %heap) gc "cangjie" {
  %a = alloca %Box
  %b = alloca %Box
  store ptr addrspace(1) %heap, ptr %a
  store ptr addrspace(1) %heap, ptr %b
  %which = select i1 %cond, ptr %a, ptr %b
  call void @poll()
  call void @consume(ptr %which)
  ret void
}
