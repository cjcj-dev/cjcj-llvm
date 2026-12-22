; RUN: llc -mtriple=x86_64-apple-darwin -O2 -filetype=obj %s -o - | llvm-objdump -dr - | FileCheck %s

; The first load gets the address of the metadata slot from the GOT.
; The return handler's external symbol already has the Mach-O prefix.
; CHECK-LABEL: <_preinit>:
; CHECK: X86_64_RELOC_GOT_LOAD __CJMetadataStart@GOTPCREL
; CHECK-NEXT: movq (%rax), %rdi
; CHECK: X86_64_RELOC_BRANCH _CJ_MRT_PreInitializePackage
; CHECK: X86_64_RELOC_GOT _CJ_MCC_HandleReturnSafepoint@GOTPCREL

declare void @CJ_MRT_PreInitializePackage(ptr)

define void @preinit() gc "cangjie" {
  call void @CJ_MRT_PreInitializePackage(ptr null)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
