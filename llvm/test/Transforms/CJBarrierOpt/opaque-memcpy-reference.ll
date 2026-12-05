; RUN: not --crash opt -opaque-pointers -passes=cj-barrier-opt -disable-output %s 2>&1 | FileCheck %s

%Mixed = type { i64, ptr addrspace(1) }
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1 immarg)

; The heap destination's GEP identifies a reference, even when the source
; is an opaque argument without a known layout.
; CHECK: LLVM ERROR: Need write barrier in function: copy_reference!!!
define void @copy_reference(ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  %field = getelementptr %Mixed, ptr addrspace(1) %dst, i32 0, i32 1
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %field, ptr %src, i64 8, i1 false)
  ret void
}
