; RUN: llc -O2 --cangjie-pipeline -mtriple=thumbv7-linux-gnueabihf -filetype=obj < %s | llvm-objdump -d -r - | FileCheck %s --check-prefix=THUMBOBJ
; RUN: llc -O2 --cangjie-pipeline -mtriple=thumbv7-linux-gnueabihf < %s | FileCheck %s --check-prefix=THUMBASM
; RUN: llc -O2 --cangjie-pipeline -mtriple=armv7a-linux-gnu < %s | FileCheck %s --check-prefix=ARMASM
; RUN: llc -O2 --cangjie-pipeline -mtriple=armv7a-linux-gnu -filetype=obj < %s | llvm-objdump -d -r - | FileCheck %s --check-prefix=ARMOBJ

declare void @callee()
declare void @CJ_MRT_PreInitializePackage(i8*)
declare void @CJ_MCC_C2NStub()
declare token @llvm.cj.gc.statepoint(...)

@c_target.CJStubGV = external global i8*
declare !CallFrameSizeForCJFFI !0 void @c_target() #0

define void @thumb_statepoint_direct_and_indirect(void ()* %fp) gc "cangjie" {
; THUMBOBJ-LABEL: <thumb_statepoint_direct_and_indirect>:
; THUMBOBJ:       bl {{.*}} <thumb_statepoint_direct_and_indirect
; THUMBOBJ-NEXT:  R_ARM_THM_CALL callee
; THUMBOBJ:       blx r{{[0-9]+}}
entry:
  %t1 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @callee, i32 0, i32 0)
  %t2 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* %fp, i32 0, i32 0)
  ret void
}

define void @thumb_c2n_stub_large_frame() gc "cangjie" {
; THUMBASM-LABEL: thumb_c2n_stub_large_frame:
; THUMBASM:       ldr.w r12, [[L1:\.Ltmp[0-9]+]]
; THUMBASM-NEXT:  [[L0:\.Ltmp[0-9]+]]:
; THUMBASM-NEXT:  add r12, pc
; THUMBASM-NEXT:  ldr.w r12, [r12]
; THUMBASM-NEXT:  sub.w sp, sp, #8
; THUMBASM-NEXT:  str.w r12, [sp]
; THUMBASM-NEXT:  movw r12, #0
; THUMBASM-NEXT:  movt r12, #1
; THUMBASM-NEXT:  str.w r12, [sp, #4]
; THUMBASM-NEXT:  bl CJ_MCC_C2NStub
; THUMBASM:       b.w [[L2:\.Ltmp[0-9]+]]
; THUMBASM:       .p2align 2
; THUMBASM-NEXT:  [[L1]]:
; THUMBASM-NEXT:  .long c_target.CJStubGV-([[L0]]+4)
; THUMBOBJ-LABEL: <thumb_c2n_stub_large_frame>:
; THUMBOBJ:       ldr.w r12, [pc, #{{[0-9]+}}]
; THUMBOBJ-NEXT:  add r12, pc
; THUMBOBJ-NEXT:  ldr.w r12, [r12]
; THUMBOBJ-NEXT:  sub.w sp, sp, #8
; THUMBOBJ-NEXT:  str.w r12, [sp]
; THUMBOBJ-NEXT:  movw r12, #0
; THUMBOBJ-NEXT:  movt r12, #1
; THUMBOBJ-NEXT:  str.w r12, [sp, #4]
; THUMBOBJ-NEXT:  bl {{.*}}
; THUMBOBJ-NEXT:  R_ARM_THM_CALL CJ_MCC_C2NStub
; THUMBOBJ:       b.w
entry:
  %t = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void ()* @c_target, i32 0, i32 0)
  ret void
}

define void @arm_and_thumb_preinit() gc "cangjie" {
; ARMASM-LABEL: arm_and_thumb_preinit:
; ARMASM:       ldr r0, [[AL1:\.Ltmp[0-9]+]]
; ARMASM-NEXT:  [[AL0:\.Ltmp[0-9]+]]:
; ARMASM-NEXT:  add r0, pc, r0
; ARMASM-NEXT:  bl CJ_MRT_PreInitializePackage
; ARMASM:       b [[AL2:\.Ltmp[0-9]+]]
; ARMASM-NEXT:  [[AL1]]:
; ARMASM-NEXT:  .long __CJMetadataStart-([[AL0]]+8)
; THUMBASM-LABEL: arm_and_thumb_preinit:
; THUMBASM:       ldr.w r0, [[TL1:\.Ltmp[0-9]+]]
; THUMBASM-NEXT:  [[TL0:\.Ltmp[0-9]+]]:
; THUMBASM-NEXT:  add r0, pc
; THUMBASM-NEXT:  bl CJ_MRT_PreInitializePackage
; THUMBASM:       b.w [[TL2:\.Ltmp[0-9]+]]
; THUMBASM:       .p2align 2
; THUMBASM-NEXT:  [[TL1]]:
; THUMBASM-NEXT:  .long __CJMetadataStart-([[TL0]]+4)
; THUMBOBJ-LABEL: <arm_and_thumb_preinit>:
; THUMBOBJ:       ldr.w r0, [pc, #{{[0-9]+}}]
; THUMBOBJ-NEXT:  add r0, pc
; THUMBOBJ-NEXT:  bl {{.*}}
; THUMBOBJ-NEXT:  R_ARM_THM_CALL CJ_MRT_PreInitializePackage
; ARMOBJ-LABEL: <arm_and_thumb_preinit>:
; ARMOBJ:       ldr r0, [pc, #{{[0-9]+}}]
; ARMOBJ-NEXT:  add r0, pc, r0
; ARMOBJ-NEXT:  bl {{.*}}
; ARMOBJ-NEXT:  R_ARM_CALL CJ_MRT_PreInitializePackage
entry:
  call void @CJ_MRT_PreInitializePackage(i8* null)
  ret void
}

define double @thumb_nongc_stub_and_preinit_with_cp() {
; THUMBASM-LABEL: thumb_nongc_stub_and_preinit_with_cp:
; THUMBASM:       bl CJ_MRT_PreInitializePackage
; THUMBASM:       .p2align 2
; THUMBASM:       bl CJ_MCC_C2NStub
; THUMBASM:       .p2align 2
; THUMBOBJ-LABEL: <thumb_nongc_stub_and_preinit_with_cp>:
; THUMBOBJ:       R_ARM_THM_CALL CJ_MRT_PreInitializePackage
; THUMBOBJ:       R_ARM_THM_CALL CJ_MCC_C2NStub
entry:
  call void @CJ_MRT_PreInitializePackage(i8* null)
  call void @c_target()
  ret double 3.141592653589793
}

attributes #0 = { "cj2c" }
!0 = !{i32 65536}
!llvm.ident = !{}
