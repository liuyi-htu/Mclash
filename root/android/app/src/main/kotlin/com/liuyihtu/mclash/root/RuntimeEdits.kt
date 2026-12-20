package com.liuyihtu.mclash.root

/** Serialize admission, without holding a lock during subscription downloads. */
internal object RuntimeEdits {
    private var activeEdits = 0
    private var exclusiveEdit = false

    fun <T> edit(checkAdmission: () -> Unit, block: () -> T): T =
        edit(checkAdmission, exclusive = false, block = block)

    fun <T> delete(checkAdmission: () -> Unit, block: () -> T): T =
        edit(checkAdmission, exclusive = true, block = block)

    private fun <T> edit(checkAdmission: () -> Unit, exclusive: Boolean, block: () -> T): T {
        synchronized(this) {
            check(!exclusiveEdit && (!exclusive || activeEdits == 0)) { "配置正在保存或删除，请稍后再试" }
            checkAdmission()
            activeEdits++
            exclusiveEdit = exclusive
        }
        try {
            return block()
        } finally {
            synchronized(this) {
                activeEdits--
                if (exclusive) exclusiveEdit = false
            }
        }
    }

    @Synchronized
    fun start(accept: () -> Unit) {
        check(activeEdits == 0) { "配置正在保存或更新，请完成后再启动代理" }
        accept()
    }
}
