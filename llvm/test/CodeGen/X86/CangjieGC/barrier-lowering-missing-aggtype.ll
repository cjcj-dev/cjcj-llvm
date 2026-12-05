; RUN: llc --cangjie-pipeline -mtriple=x86_64 -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s
; RUN: sed 's/ptr %record, i64 112/ptr %unknown, i64 112/' %s > %t
; RUN: not llc --cangjie-pipeline -mtriple=x86_64 -o /dev/null %t 2>&1 | FileCheck %s --check-prefix=UNKNOWN

; verifySourceSetsPost copies a whole 112-byte stack record. The reference
; in word one sets bit one of the tagged inline bitmap.
%Record = type { i64, ptr addrspace(1), [12 x i64] }
define void @write(ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %unknown) gc "cangjie" {
  %record = alloca %Record
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %base, ptr addrspace(1) %dst, ptr %record, i64 112)
  ret void
}
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)
; CHECK-LABEL: define void @write(
; CHECK: call void @CJ_MCC_WriteStructField({{.*}}ptr inttoptr (i64 -9223372036854775806 to ptr))
; UNKNOWN: CJBarrierLowering: missing AggType
; UNKNOWN-SAME: copy does not prove a struct layout
