#[derive(Default)]
pub struct Layout {
    pub items: Vec<(usize, u16, u16)>,
    pub hits: Vec<Option<usize>>,
    pub rules: Vec<u16>,
    pub page: usize,
}

pub fn layout(
    height: u16,
    count: usize,
    controls: usize,
    cuts: &[usize],
    selected: usize,
    first: &mut usize,
) -> Layout {
    let available = height as usize - 3;
    let header = controls + cuts.len();
    let gap = controls > 0 && controls < count && available >= header + 3;
    let header = header + usize::from(gap);
    let pin = header < available;
    let pinned = if pin { controls } else { 0 };
    let step = if height >= 15 && available >= header + 2 {
        2
    } else {
        1
    };
    let mut rows = Layout {
        hits: vec![None; height as usize],
        ..Default::default()
    };
    let room = if pin { available - header } else { available };
    let page = room / step;
    *first = (*first)
        .min(selected)
        .min(count.saturating_sub(page))
        .max((selected + 1).saturating_sub(page))
        .max(pinned);
    if !pin {
        while selected + 1 - *first
            + cuts
                .iter()
                .filter(|&&i| *first < i && i <= selected)
                .count()
            > available
        {
            *first += 1;
        }
    }
    let mut y = 2;
    for i in (0..pinned).chain(*first..count) {
        if gap && i == *first {
            y += 1;
        }
        if cuts.contains(&i) && y > 2 {
            rows.rules.push(y as u16);
            y += 1;
        }
        let size = if i < pinned { 1 } else { step };
        if y + size > height as usize - 1 {
            break;
        }
        rows.items.push((i, y as u16, size as u16));
        rows.hits[y..y + size].fill(Some(i));
        if i >= pinned {
            rows.page += 1;
        }
        y += size;
    }
    rows
}
