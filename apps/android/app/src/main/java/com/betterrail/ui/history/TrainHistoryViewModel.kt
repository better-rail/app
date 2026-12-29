package com.betterrail.ui.history

import androidx.lifecycle.ViewModel
import com.betterrail.data.history.TrainHistory
import com.betterrail.data.history.TrainHistoryKey
import com.betterrail.data.history.TrainHistoryRepository
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.mapNotNull
import javax.inject.Inject

@HiltViewModel
class TrainHistoryViewModel @Inject constructor(private val repository: TrainHistoryRepository) : ViewModel() {
    fun history(key: TrainHistoryKey): Flow<TrainHistory> = repository.history(key).mapNotNull { it.data }
}
