; RUN: opt -S -passes='cj-gcinstr-replace,cj-gcinstr-restore' < %s | FileCheck %s
; RUN: opt -S -passes=cj-gcinstr-replace < %s | FileCheck %s --check-prefix=STORE
; RUN: opt -passes=cj-gcinstr-replace < %s | llvm-dis | llvm-as | opt -S -passes=cj-gcinstr-restore | FileCheck %s
; STORE-LABEL: define void @weak(
; STORE: store cj_strength(2)
; STORE-LABEL: define void @legacy(
; STORE: store i8 addrspace(1)*
; The static access decorator must survive the product store optimization path.
define void @weak(i8 addrspace(1)* %value, i8 addrspace(1)* %base) gc "cangjie" {
; CHECK-LABEL: define void @weak(
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref({{.*}}i32 2)
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 2)
  ret void
}
define void @legacy(i8 addrspace(1)* %value, i8 addrspace(1)* %base) gc "cangjie" {
; CHECK-LABEL: define void @legacy(
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref({{.*}}%slot)
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %value, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret void
}
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
