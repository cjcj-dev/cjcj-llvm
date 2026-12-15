; RUN: opt -passes=cj-ir-verifier -disable-output %s
; RUN: sed 's/%obj, i32 2/%obj, i32 1/' %s > %t
; RUN: not --crash opt -passes=cj-ir-verifier -disable-output %t 2>&1 | FileCheck %s
; CHECK: Struct barrier AggType disagrees with operand layout.

target triple = "wasm32-unknown-wasi"
target datalayout = "e-p:32:32-p1:32:32-i64:64"
%Array = type { ptr addrspace(1), i64, i64 }
%List = type { %Array, i64, i64 }
@layout = external global %List
@ti = external global i8, !RelatedType !0

define void @read_first_field() gc "cangjie" {
  %tmp = alloca %Array
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 48)
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 2
  %field = getelementptr inbounds %List, ptr addrspace(1) %payload, i32 0, i32 0
  call void @llvm.cj.gcread.struct.i64(ptr %tmp, ptr addrspace(1) %obj, ptr addrspace(1) %field, i64 24), !AggType !1
  ret void
}
declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%List undef}
!1 = !{%Array undef}
