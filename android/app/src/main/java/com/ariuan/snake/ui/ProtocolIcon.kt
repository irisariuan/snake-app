package com.ariuan.snake.ui

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ariuan.snake.R
import com.ariuan.snake.SnakeyProtocol
import com.ariuan.snake.tr

// The snakey protocol icons (assets/protocols) as vector drawables
// (res/drawable/ic_protocol_*.xml, made by assets/generate-protocol-icons.py).
// Icon() tints them with LocalContentColor, the colour of the text beside
// them, so they follow light and dark theme.

val SnakeyProtocol.iconRes: Int
    get() = when (this) {
        SnakeyProtocol.MAMBA -> R.drawable.ic_protocol_mamba
        SnakeyProtocol.KRAIT -> R.drawable.ic_protocol_krait
        SnakeyProtocol.COBRA -> R.drawable.ic_protocol_cobra
        SnakeyProtocol.VIPER -> R.drawable.ic_protocol_viper
        SnakeyProtocol.BOA -> R.drawable.ic_protocol_boa
    }

/** The protocol's icon. The name is said beside it, so it is not read out again. */
@Composable
fun ProtocolIcon(protocol: SnakeyProtocol, size: Dp = 18.dp, modifier: Modifier = Modifier) {
    Icon(painterResource(protocol.iconRes), contentDescription = null, modifier = modifier.size(size))
}

/** The protocol a status line names ("Connected over Mamba · …"), if any. */
fun protocolNamedIn(text: String): SnakeyProtocol? =
    SnakeyProtocol.entries.firstOrNull { text.contains(tr(" over {0}", it.title)) }

/** The icon as a slot for a list row or chip, or null without a protocol. */
fun protocolIconSlot(protocol: SnakeyProtocol?, size: Dp = 18.dp): (@Composable () -> Unit)? =
    protocol?.let { p -> @Composable { ProtocolIcon(p, size) } }
