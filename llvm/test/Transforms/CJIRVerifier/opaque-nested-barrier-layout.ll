; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %s
; RUN: sed 's/^%ConcreteTuple =.*/%ConcreteTuple = type { i64, ptr addrspace(1) }/' %s > %t
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t 2>&1 | FileCheck %s
; CHECK: Struct barrier AggType disagrees with operand layout.
; CHECK-NEXT: call void @llvm.cj.gcread.struct
; CHECK: Struct barrier AggType disagrees with operand layout.
; CHECK-NEXT: call void @llvm.cj.gcwrite.struct
; CHECK: in function copy_field

target datalayout = "e-p:64:64-p1:64:64"
%GenericTuple = type { ptr addrspace(1), ptr addrspace(1) }
%ConcreteTuple = type { ptr addrspace(1), ptr addrspace(1) }
%Generic = type { i1, %GenericTuple }
%Concrete = type { i1, %ConcreteTuple }
%Object = type { i64, %Generic }

define void @copy_field(ptr addrspace(1) %owner) gc "cangjie" {
  %field = getelementptr %Object, ptr addrspace(1) %owner, i32 0, i32 1
  %tmp = alloca %Concrete
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 24, i1 false)
  call void @llvm.cj.gcread.struct(ptr %tmp, ptr addrspace(1) %owner, ptr addrspace(1) %field, i64 24), !AggType !0
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %field, ptr %tmp, i64 24), !AggType !0
  ret void
}

declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.cj.gcread.struct(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)
!0 = !{%Concrete undef}
