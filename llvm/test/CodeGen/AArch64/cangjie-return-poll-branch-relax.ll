; RUN: llc -mtriple=aarch64-linux-gnu -aarch64-cbz-offset-bits=4 < %s | FileCheck %s --check-prefixes=CHECK,FAR
; RUN: llc -mtriple=arm64-apple-darwin -aarch64-cbz-offset-bits=4 < %s | FileCheck %s --check-prefixes=CHECK,FAR
; RUN: llc -mtriple=aarch64-linux-gnu -aarch64-cbz-offset-bits=5 < %s | FileCheck %s --check-prefixes=CHECK,ELF5
; RUN: llc -mtriple=arm64-apple-darwin -aarch64-cbz-offset-bits=5 < %s | FileCheck %s --check-prefixes=CHECK,MACHO5
; RUN: llc -mtriple=aarch64-linux-gnu -filetype=obj < %s | llvm-objdump -d --no-show-raw-insn - | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=arm64-apple-darwin -filetype=obj < %s | llvm-objdump -d --no-show-raw-insn - | FileCheck %s --check-prefix=OBJ

; RET_ReallyLR is expanded to RET before branch relaxation, and AsmPrinter
; emits the return poll in front of that RET. Branch relaxation must count the
; whole poll: 40 bytes on ELF, 48 on Mach-O, both including the RET.

; Skipping the first return is 52 bytes on ELF and 60 on Mach-O, which is out
; of range for 4 offset bits (28 bytes).
define void @poll(i64 %v, ptr %p) gc "cangjie" {
; CHECK-LABEL: {{^_?}}poll:
; FAR:         cbnz x0, [[NEAR:\.?LBB[0-9_]+]]
; FAR-NEXT:    b [[TARGET:\.?LBB[0-9_]+]]
; FAR:         [[NEAR]]:
; FAR:         br x9
; FAR:         ret
; FAR:         [[TARGET]]:
entry:
  %c = icmp eq i64 %v, 0
  br i1 %c, label %far, label %near

near:
  store volatile i32 1, ptr %p
  ret void

far:
  store volatile i32 2, ptr %p
  store volatile i32 3, ptr %p
  ret void
}

; The Mach-O descriptor operand decides this one: 60 bytes on ELF is the last
; distance 5 offset bits can reach, 68 bytes on Mach-O is too far.
define void @poll_descriptor(i64 %v, ptr %p) gc "cangjie" {
; CHECK-LABEL: {{^_?}}poll_descriptor:
; ELF5:          cbz x0, .LBB
; MACHO5:        cbnz x0, [[NEAR5:LBB[0-9_]+]]
; MACHO5-NEXT:   b LBB
; MACHO5:        [[NEAR5]]:
entry:
  %c = icmp eq i64 %v, 0
  br i1 %c, label %far, label %near

near:
  call void asm sideeffect ".space 8", ""()
  store volatile i32 1, ptr %p
  ret void

far:
  store volatile i32 2, ptr %p
  store volatile i32 3, ptr %p
  ret void
}

; No poll is emitted here, so the return stays 4 bytes and needs no relaxation.
define void @no_poll(i64 %v, ptr %p) "gc-leaf-function" gc "cangjie" {
; CHECK-LABEL: {{^_?}}no_poll:
; CHECK:         cbz x0, {{\.?}}LBB
; CHECK-NOT:     br x9
; CHECK:         ret
entry:
  %c = icmp eq i64 %v, 0
  br i1 %c, label %far, label %near

near:
  store volatile i32 1, ptr %p
  ret void

far:
  store volatile i32 2, ptr %p
  store volatile i32 3, ptr %p
  ret void
}

; A real TBZ reaches 32764 bytes. The poll pushes this one past the limit, so
; without relaxation the assembler rejects the fixup. The branch weights keep
; the long block on the fallthrough path.
define void @large(i64 %v, ptr %p) gc "cangjie" {
; OBJ-LABEL: large>:
; OBJ-NEXT:    tbnz w0, #0x0, 0x{{[0-9a-f]+}} <{{_?}}large+0x8>
; OBJ-NEXT:    b 0x{{[0-9a-f]+}} <{{_?}}large+0x80{{14|1c}}>
entry:
  %b = and i64 %v, 1
  %c = icmp eq i64 %b, 0
  br i1 %c, label %far, label %near, !prof !1

near:
  call void asm sideeffect ".space 32740", ""()
  ret void

far:
  store volatile i32 2, ptr %p
  store volatile i32 3, ptr %p
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
!1 = !{!"branch_weights", i32 1, i32 1000}
