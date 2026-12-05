; RUN: opt -passes='cj-gcinstr-replace,cj-gcinstr-restore,verify' -S %s | FileCheck %s --implicit-check-not=GC_Read_Ref_IID --implicit-check-not=GC_Write_Ref_IID

; Restore marked accesses and unmarked scalar accesses in managed code.
; Only the temporary markers disappear after the round trip.
define i8 addrspace(1)* @mixed(i8 addrspace(1)* %base,
                              i8 addrspace(1)* addrspace(1)* %plain) gc "cangjie" {
; CHECK-LABEL: define i8 addrspace(1)* @mixed(
; CHECK: %[[REF:.*]] = call i8 addrspace(1)* @llvm.cj.gcread.ref
; CHECK-NEXT: call void {{.*}}@llvm.cj.gcwrite.ref(i8 addrspace(1)* %[[REF]],
; CHECK: %[[PLAIN:.*]] = call i8 addrspace(1)* @llvm.cj.gcread.ref({{.*}}%plain)
; CHECK-NEXT: ret i8 addrspace(1)* %[[PLAIN]]
  %slot = bitcast i8 addrspace(1)* %base to i8 addrspace(1)* addrspace(1)*
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %ref, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  %plain.ref = load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %plain
  ret i8 addrspace(1)* %plain.ref
}

define i8 addrspace(1)* @unmanaged(i8 addrspace(1)* %base,
                                  i8 addrspace(1)* addrspace(1)* %slot) {
; CHECK-LABEL: define i8 addrspace(1)* @unmanaged(
; CHECK-NEXT: %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref
; CHECK-NEXT: ret i8 addrspace(1)* %ref
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot)
  ret i8 addrspace(1)* %ref
}

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
