package com.follow.clash.service

internal fun packageNameForUid(uid: Int, lookup: (Int) -> Array<String>?): String =
    lookup(uid)?.firstOrNull()?.takeIf { it.isNotEmpty() }.orEmpty()
