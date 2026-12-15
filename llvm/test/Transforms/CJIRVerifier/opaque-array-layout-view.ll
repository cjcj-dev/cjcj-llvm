; RUN: opt -opaque-pointers -passes=cj-ir-verifier -disable-output %s
; RUN: sed 's/^%Element2 =.*/%Element2 = type <{ i64 }>/' %s > %t.packed
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t.packed 2>&1 | FileCheck %s
; RUN: sed 's/\[0 x %Element2\]/[1 x %Element2]/' %s > %t.count
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t.count 2>&1 | FileCheck %s
; CHECK: Array copy GEP disagrees with the known array layout.
; CHECK: in function read_element

target datalayout = "e-p:64:64-p1:64:64"
%ArrayBase = type { ptr, i64 }
%Element1 = type { i64 }
%Element2 = type { i64 }
%ArrayLayout.Generic = type { %ArrayBase, [0 x %Element1] }
%ArrayLayout.Concrete = type { %ArrayBase, [0 x %Element2] }
@layout = external global %ArrayLayout.Generic
@ti = external global i8, !RelatedType !0

define void @read_element(i64 %n) gc "cangjie" {
  %tmp = alloca %Element2
  %array = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 %n, i64 8)
  %field = getelementptr %ArrayLayout.Concrete, ptr addrspace(1) %array, i32 0, i32 1, i32 0
  call void @llvm.memcpy.p0.p1.i64(ptr %tmp, ptr addrspace(1) %field, i64 8, i1 false)
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%ArrayLayout.Generic undef}
