package com.dsh.musicorganizer.musicorganizer

/**
 * 已取消批次令牌的容器（纯 Kotlin，不依赖 Android 框架，可直接 JVM 单测）。
 *
 * ## 为什么要单独抽出来
 *
 * 原来这段是 `MainActivity` 里的一个匿名 `LinkedHashMap` 子类：
 *
 * ```kotlin
 * private val cancelledTokens = Collections.synchronizedMap(
 *     object : LinkedHashMap<String, Long>() {
 *         override fun removeEldestEntry(...) = size > 256
 *     }
 * )
 * ```
 *
 * 匿名子类**没法单测**（要先造一个 Activity 与 Android 运行环境），于是这段
 * 逻辑长期只有「真机点一遍」这一种验证方式。抽成普通类之后可以在 JVM 上直接测。
 *
 * ## 这段逻辑要防的事（2026-11-27 审查 T-19）
 *
 * 用户取消批量任务后，池子里排队的调用仍会跑完再丢结果，白占 provider。
 * Dart 侧把令牌置位，排队任务执行前先看一眼，已取消就直接返回错误、不碰磁盘。
 *
 * **旧实现是「超过 32 个就 `clear()`」**，这会把仍在排队的任务令牌一并清掉，
 * 表现为「点了取消没反应、任务照样跑完」。现在改成按插入顺序淘汰最老的，
 * 上限 256 —— 只要在途任务数不超过 256，它们的令牌就不会被误清。
 */
class CancelledTokenStore(
    /** 最多保留多少个令牌；超过后按插入顺序淘汰最老的。 */
    private val maxSize: Int = DEFAULT_MAX_SIZE,
) {

    companion object {
        /**
         * 默认上限。
         *
         * 为什么是 256：正常使用下同时在途的批量任务只有个位数，
         * 256 留了极宽裕的余量；同时又不至于无限增长（每个令牌只是一条
         * `String -> Long`，256 条约几 KB）。
         */
        const val DEFAULT_MAX_SIZE: Int = 256
    }

    init {
        require(maxSize > 0) { "maxSize 必须为正数，实际是 $maxSize" }
    }

    // 按插入顺序淘汰：LinkedHashMap 默认就是插入序（accessOrder = false）。
    private val map = object : LinkedHashMap<String, Long>(16, 0.75f, false) {
        override fun removeEldestEntry(
            eldest: MutableMap.MutableEntry<String, Long>?
        ): Boolean = size > maxSize
    }

    /** 记一个已取消的令牌（[at] 是取消时刻的毫秒时间戳，仅用于排查）。 */
    @Synchronized
    fun mark(token: String, at: Long = System.currentTimeMillis()) {
        map[token] = at
    }

    /** 该令牌是否已被取消。排队任务执行前必须调一次。 */
    @Synchronized
    fun isCancelled(token: String): Boolean = map.containsKey(token)

    /** 清掉一个令牌（任务真正结束后调用，避免长期占位）。 */
    @Synchronized
    fun forget(token: String) {
        map.remove(token)
    }

    /** 当前保存的令牌数（测试与排查用）。 */
    @Synchronized
    fun size(): Int = map.size

    /** 当前保存的全部令牌（按插入顺序，测试用）。 */
    @Synchronized
    fun snapshot(): List<String> = map.keys.toList()
}
