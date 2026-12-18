# SPDX-License-Identifier: Apache-2.0
"""Stable DFS ordering, with the dependency path in invalid-cycle errors."""

from .model import RegistryError


def order(roots, children):
    result = set()
    active = []

    def visit(node):
        if node in active:
            raise RegistryError(f"cyclic type dependency: {' -> '.join((*active, node))}")
        if node in result:
            return
        active.append(node)
        for dep in children(node):
            yield from visit(dep)
        active.pop()
        result.add(node)
        yield node

    return tuple(node for root in roots for node in visit(root))