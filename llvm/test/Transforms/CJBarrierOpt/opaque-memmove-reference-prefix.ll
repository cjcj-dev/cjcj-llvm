; RUN: not --crash opt -opaque-pointers -passes=cj-barrier-opt -disable-output %s 2>&1 | FileCheck %s

%Element = type { ptr addrspace(1) }
declare void @llvm.memmove.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)

; The source points into an array. A two-element transfer includes a
; reference in the first element regardless of the destination's layout.
; CHECK: LLVM ERROR: Need write barrier in function: move_elements!!!
define void @move_elements(ptr addrspace(1) %dst, ptr %array, i64 %index) gc "cangjie" {
  %src = getelementptr %Element, ptr %array, i64 %index
  call void @llvm.memmove.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 16, i1 false)
  ret void
}
