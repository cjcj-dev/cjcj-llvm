; RUN: opt --opaque-pointers -passes=cj-barrier-split -verify-each -S %s | FileCheck %s

%Pair = type { ptr addrspace(1), ptr addrspace(1) }
%Outer = type { i64, %Pair, i64 }
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)

; AggType starts at the copied field, eight bytes into the outer object.
; CHECK-LABEL: define void @write_field(
; CHECK: load ptr addrspace(1), ptr %field
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref
; CHECK: getelementptr inbounds i8, ptr %field, i32 8
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref
; CHECK-NOT: memcpy
; CHECK: ret void
define void @write_field(ptr addrspace(1) %owner, ptr addrspace(1) %dst) gc "cangjie" {
  %outer = alloca %Outer
  %field = getelementptr %Outer, ptr %outer, i32 0, i32 1
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %field, i64 16), !AggType !0
  ret void
}

; CHECK-LABEL: define void @read_pair(
; CHECK-COUNT-2: call ptr addrspace(1) @llvm.cj.gcread.ref
; CHECK: ret void
define void @read_pair(ptr addrspace(1) %owner, ptr addrspace(1) %src) gc "cangjie" {
  %out = alloca %Pair
  call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16)
  ret void
}
!0 = !{%Pair undef}
