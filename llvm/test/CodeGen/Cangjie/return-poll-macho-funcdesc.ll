; REQUIRES: aarch64-registered-target, x86-registered-target
; RUN: llc --cangjie-pipeline -mtriple=arm64-apple-macosx15.0 -o - %s | FileCheck %s --check-prefix=A64-MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-macosx15.0 -o - %s | FileCheck %s --check-prefix=X86-MACHO
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -o - %s | FileCheck %s --check-prefix=A64-ELF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -o - %s | FileCheck %s --check-prefix=X86-ELF
;
; On Mach-O, weak/linkonce_odr coalescing leaves duplicate __cjfuncmap pairs
; pointing to the same startPC with different per-package descriptors. The
; return-poll slow stub must pass this atom's own descriptor directly:
;   - arm64 Mach-O: x10 = .Lmethod_desc.<pkg>._<fn> (before br x9)
;   - x86_64 Mach-O: %r9 = .Lmethod_desc.<pkg>._<fn> (before jmpq)
; On ELF, descriptors are resolved via the PC-relative prefix and the slow stub
; must NOT reference .Lmethod_desc.

; A64-MACHO-LABEL: _shared_generic:
; A64-MACHO: Lcj_return_slow{{[0-9]+}}:
; A64-MACHO: adrp x9, _CJ_MCC_HandleReturnSafepoint@GOTPAGE
; A64-MACHO-NEXT: ldr x9, [x9, _CJ_MCC_HandleReturnSafepoint@GOTPAGEOFF]
; A64-MACHO-NEXT: adr x17, Lfunc_begin{{[0-9]+}}
; A64-MACHO-NEXT: adr x16, Lcj_return_pc{{[0-9]+}}
; A64-MACHO-NEXT: adrp x10, .Lmethod_desc.pkgA._shared_generic@PAGE
; A64-MACHO-NEXT: add x10, x10, .Lmethod_desc.pkgA._shared_generic@PAGEOFF
; A64-MACHO-NEXT: br x9
;
; X86-MACHO-LABEL: _shared_generic:
; X86-MACHO: Lcj_return_slow{{[0-9]+}}:
; X86-MACHO-NEXT: leaq Lfunc_begin{{[0-9]+}}(%rip), %r10
; X86-MACHO-NEXT: leaq Lcj_return_pc{{[0-9]+}}(%rip), %r11
; X86-MACHO-NEXT: leaq .Lmethod_desc.pkgA._shared_generic(%rip), %r9
; X86-MACHO-NEXT: jmpq *_CJ_MCC_HandleReturnSafepoint@GOTPCREL(%rip)
;
; A64-ELF-LABEL: shared_generic:
; A64-ELF: .Lcj_return_slow{{[0-9]+}}:
; A64-ELF: adrp x9, :got:CJ_MCC_HandleReturnSafepoint
; A64-ELF-NEXT: ldr x9, [x9, :got_lo12:CJ_MCC_HandleReturnSafepoint]
; A64-ELF-NEXT: adr x17, .Lfunc_begin{{[0-9]+}}
; A64-ELF-NEXT: adr x16, .Lcj_return_pc{{[0-9]+}}
; A64-ELF-NOT: .Lmethod_desc
; A64-ELF-NEXT: br x9
;
; X86-ELF-LABEL: shared_generic:
; X86-ELF: .Lcj_return_slow{{[0-9]+}}:
; X86-ELF-NEXT: leaq .Lfunc_begin{{[0-9]+}}(%rip), %r10
; X86-ELF-NEXT: leaq .Lcj_return_pc{{[0-9]+}}(%rip), %r11
; X86-ELF-NOT: .Lmethod_desc
; X86-ELF-NEXT: jmpq *CJ_MCC_HandleReturnSafepoint@GOTPCREL(%rip)

define linkonce_odr i8 addrspace(1)* @shared_generic(i8 addrspace(1)* %p) gc "cangjie" {
  ret i8 addrspace(1)* %p
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"pkgA"}
