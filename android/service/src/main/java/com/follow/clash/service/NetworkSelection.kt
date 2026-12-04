package com.follow.clash.service

internal fun dnsNetworkPriority(validated: Boolean, transportPriority: Int, losingPenalty: Int): Int =
    (if (validated) 0 else 100) + transportPriority + losingPenalty
