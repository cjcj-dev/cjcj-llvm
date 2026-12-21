//===- CJGCState.h - Managed call effects on the current carrier ----------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_CODEGEN_CJGCSTATE_H
#define LLVM_LIB_CODEGEN_CJGCSTATE_H

#include "llvm/ADT/StringMapEntry.h"
#include "llvm/IR/LLVMContext.h"

namespace llvm {
// An empty bundle contributes ModRef independently of the callee's ordinary
// memory effects. The machine call itself orders the carrier read; no extra
// operand or instruction is required at ISel.
constexpr char CJGCStateBundle[] = "cj.gc-state";

inline unsigned getCJGCStateBundleID(LLVMContext &C) {
  return C.getOrInsertBundleTag(CJGCStateBundle)->getValue();
}
} // namespace llvm

#endif
