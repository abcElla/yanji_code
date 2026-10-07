"""Deterministic Chinese word normalization; never use individual Han characters."""
from functools import lru_cache
import logging
import re
import unicodedata
import jieba

jieba.setLogLevel(logging.WARNING)
STOP_WORDS = {"如何", "什么", "哪些", "请问", "请", "分析", "根据", "目前", "这个", "这些", "我们", "是否", "可以", "需要", "进行", "以及", "一个", "当前", "说明", "告诉", "使用", "问题"}


@lru_cache(maxsize=256)
def query_terms(query):
    query = unicodedata.normalize("NFKC", query).lower()
    terms = [word.strip() for word in jieba.cut_for_search(query, HMM=False)]
    return tuple(dict.fromkeys(word for word in terms
                              if len(word) >= 2 and re.fullmatch(r"[\w\u4e00-\u9fff]+", word)
                              and word not in STOP_WORDS))[:64]


def lexical_score(text, terms):
    text = unicodedata.normalize("NFKC", text).lower()
    return sum(text.count(term) for term in terms)
