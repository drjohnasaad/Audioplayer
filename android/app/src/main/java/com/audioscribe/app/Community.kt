package com.audioscribe.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Melodia community links. */
object Community {
    const val TELEGRAM = "https://t.me/melodiaplayer"
    /** WhatsApp Channel: leave empty until John provides it; nothing is shown while empty. */
    const val WHATSAPP = ""
    /** "Buy me a coffee" tip (PayPal QR link); opens the PayPal app or the browser. */
    const val COFFEE = "https://www.paypal.com/qrcodes/p2pqrc/4RE9FRJ4HG8CC"
    const val COFFEE_LINE = "Melodia is free. If you enjoy it, a coffee keeps it going."

    fun open(ctx: Context, url: String) {
        try { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) { }
    }

    /** The card shows once per installed version, until dismissed or tapped. */
    fun cardDue(): Boolean = Prefs.getString("community_card_seen") != BuildConfig.VERSION_NAME
    fun cardDone() = Prefs.putString("community_card_seen", BuildConfig.VERSION_NAME)
}

@Composable
fun CommunityCard() {
    val ctx = LocalContext.current
    var show by remember { mutableStateOf(Community.cardDue()) }
    if (!show) return
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).clip(RoundedCornerShape(10.dp)).background(Surface2)) {
        Row(Modifier.fillMaxWidth().clickable { Community.cardDone(); show = false; Community.open(ctx, Community.TELEGRAM) }.padding(start = 12.dp, top = 12.dp, end = 12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Filled.Send, null, tint = Color.White)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text("Join the Melodia community", color = Color.White, fontWeight = FontWeight.SemiBold)
                Text("News, tips and feedback on Telegram", color = Gray, fontSize = 12.sp)
            }
            IconButton(onClick = { Community.cardDone(); show = false }) { Icon(Icons.Filled.Close, "Dismiss", tint = Gray) }
        }
        Row(Modifier.fillMaxWidth().padding(start = 48.dp, end = 12.dp, top = 4.dp, bottom = 12.dp), horizontalArrangement = Arrangement.End) {
            Text("☕ Buy me a coffee", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.clip(RoundedCornerShape(50)).border(1.dp, Color.White.copy(alpha = 0.6f), RoundedCornerShape(50))
                    .clickable { Community.open(ctx, Community.COFFEE) }.padding(horizontal = 12.dp, vertical = 6.dp)
                    .semantics { contentDescription = "Buy me a coffee. " + Community.COFFEE_LINE })
        }
    }
}
