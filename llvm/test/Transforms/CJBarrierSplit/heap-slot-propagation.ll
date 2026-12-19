; RUN: opt -passes=cj-barrier-split -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-split -S < %s | FileCheck %s

; !cj.heap.slot on a split gcread.struct / gcwrite.struct must reach every
; produced gcread.ref / gcwrite.ref. An untagged struct barrier must stay
; untagged (negative control).

%record = type { i8 addrspace(1)*, i8 addrspace(1)* }
%objlayout = type { i8*, %record }

declare void @llvm.cj.gcread.struct(i8*, i8 addrspace(1)*, i8 addrspace(1)*, i64)
declare void @llvm.cj.gcwrite.struct(i8 addrspace(1)*, i8 addrspace(1)*, i8*, i64)

; CHECK-LABEL: define void @read_tagged(
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* {{.*}}, !cj.heap.slot [[HS:![0-9]+]]
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* {{.*}}, !cj.heap.slot [[HS]]
; CHECK-NOT: @llvm.cj.gcread.struct
; CHECK: ret void
define void @read_tagged(i8 addrspace(1)* %this, %record* %value) gc "cangjie" {
entry:
  %0 = bitcast i8 addrspace(1)* %this to %objlayout addrspace(1)*
  %1 = getelementptr inbounds %objlayout, %objlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record* %value to i8*
  call void @llvm.cj.gcread.struct(i8* %3, i8 addrspace(1)* %this, i8 addrspace(1)* %2, i64 16), !cj.heap.slot !0
  ret void
}

; CHECK-LABEL: define void @write_tagged(
; CHECK: store cj_strength(1) i8 addrspace(1)* {{.*}}, !cj.heap.slot [[HS]]
; CHECK: store cj_strength(1) i8 addrspace(1)* {{.*}}, !cj.heap.slot [[HS]]
; CHECK-NOT: @llvm.cj.gcwrite.struct
; CHECK: ret void
define void @write_tagged(i8 addrspace(1)* %this, %record* %value) gc "cangjie" {
entry:
  %0 = bitcast i8 addrspace(1)* %this to %objlayout addrspace(1)*
  %1 = getelementptr inbounds %objlayout, %objlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record* %value to i8*
  call void @llvm.cj.gcwrite.struct(i8 addrspace(1)* %this, i8 addrspace(1)* %2, i8* %3, i64 16), !cj.heap.slot !0
  ret void
}

; CHECK-LABEL: define void @read_untagged(
; CHECK-NOT: !cj.heap.slot
; CHECK: ret void
define void @read_untagged(i8 addrspace(1)* %this, %record* %value) gc "cangjie" {
entry:
  %0 = bitcast i8 addrspace(1)* %this to %objlayout addrspace(1)*
  %1 = getelementptr inbounds %objlayout, %objlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record* %value to i8*
  call void @llvm.cj.gcread.struct(i8* %3, i8 addrspace(1)* %this, i8 addrspace(1)* %2, i64 16)
  ret void
}

; CHECK: [[HS]] = !{}
!0 = !{}
